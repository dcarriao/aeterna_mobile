import assert from 'node:assert/strict';
import fs from 'node:fs';

const args = process.argv.slice(2);
const has = (name) => args.includes(name);

function optionValue(name, fallback = null) {
  const index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length && !args[index + 1].startsWith('--')
    ? args[index + 1]
    : fallback;
}

function optionValues(names) {
  const values = [];
  for (let index = 0; index < args.length; index += 1) {
    if (!names.includes(args[index])) continue;
    for (let cursor = index + 1; cursor < args.length && !args[cursor].startsWith('--'); cursor += 1) {
      values.push(args[cursor]);
      index = cursor;
    }
  }
  return values;
}

function selectedModels() {
  const values = optionValues(['--models', '--model']);
  const models = values.flatMap((value) => value.split(',')).map((value) => value.trim()).filter(Boolean);
  return [...new Set(models)];
}

const fixturePath = optionValue('--fixture', 'scripts/fixtures/r216_curator_complete_conversations.json');
const pricesPath = optionValue('--prices', 'scripts/fixtures/r216_openai_standard_prices.json');
const models = selectedModels();
const repeats = Number(optionValue('--repeats', '1'));
const maxOutputTokens = Number(optionValue('--max-output', '900'));
const interactive = has('--interactive');
const dryRun = has('--dry-run');
const listModels = has('--list-models');
const jsonMode = optionValue('--json-mode', 'json_object');
const outputPath = optionValue('--output');
const apiKey = process.env.OPENAI_API_KEY?.trim();

if (listModels) {
  if (!apiKey) throw new Error('OPENAI_API_KEY=missing');
  const response = await fetch('https://api.openai.com/v1/models', {
    headers: { Authorization: `Bearer ${apiKey}` },
  });
  if (!response.ok) throw new Error(`models_${response.status}`);
  const body = await response.json();
  const available = (body.data || []).map((model) => ({
    id: model.id,
    created: model.created ?? null,
    owned_by: model.owned_by ?? null,
  }));
  process.stdout.write(`${JSON.stringify({
    requested_models: models,
    available_requested_models: available.filter((model) => models.includes(model.id)),
    models: available,
  }, null, 2)}\n`);
  process.exit(0);
}

if (models.length === 0) throw new Error('Pass --models or repeated --model values explicitly.');
if (!Number.isInteger(repeats) || repeats < 1) throw new Error('--repeats must be a positive integer.');
if (!Number.isInteger(maxOutputTokens) || maxOutputTokens < 1) throw new Error('--max-output must be a positive integer.');
if (!['json_object', 'none'].includes(jsonMode)) throw new Error('--json-mode must be json_object or none.');
if (!dryRun && !apiKey) throw new Error('OPENAI_API_KEY=missing');

const fixture = JSON.parse(fs.readFileSync(fixturePath, 'utf8'));
assert(Array.isArray(fixture.scenarios) && fixture.scenarios.length > 0);
const priceDocument = JSON.parse(fs.readFileSync(pricesPath, 'utf8'));
const prices = priceDocument.prices || priceDocument;

function profileFor(model) {
  if (model.startsWith('gpt-5')) {
    return {
      family: 'gpt-5',
      endpoint: '/v1/chat/completions',
      max_completion_tokens: maxOutputTokens,
      temperature: null,
      response_format: jsonMode === 'none' ? null : { type: 'json_object' },
      note: 'temperature omitted; max_tokens replaced by max_completion_tokens',
    };
  }
  return {
    family: 'legacy-chat',
    endpoint: '/v1/chat/completions',
    max_tokens: maxOutputTokens,
    temperature: 0.2,
    response_format: jsonMode === 'none' ? null : { type: 'json_object' },
    note: 'legacy Chat Completions profile; use only for explicit reference models',
  };
}

function finalMessages(scenario) {
  return [
    { role: 'system', content: fixture.system },
    ...scenario.history,
    { role: 'user', content: scenario.task },
  ];
}

function interactivePlan(scenario) {
  const messages = [{ role: 'system', content: fixture.system }];
  const requests = [];
  for (const item of scenario.history) {
    messages.push(item);
    if (item.role !== 'user') continue;
    const turnMessages = [
      ...messages,
      {
        role: 'user',
        content: 'Atualize o conhecimento sem inventar fatos. Retorne JSON com resposta e conhecimento.',
      },
    ];
    requests.push(turnMessages);
    messages.push({ role: 'assistant', content: '[turn_result_placeholder]' });
  }
  requests.push([...messages, { role: 'user', content: scenario.task }]);
  return requests;
}

function plansForScenario(scenario) {
  return interactive ? interactivePlan(scenario) : [finalMessages(scenario)];
}

function proxyScore(scenario, text) {
  const normalized = text.toLocaleLowerCase('pt-BR');
  const requiredPresent = scenario.required_claims.filter((claim) => normalized.includes(claim.toLocaleLowerCase('pt-BR')));
  const forbiddenPresent = scenario.forbidden_claims.filter((claim) => normalized.includes(claim.toLocaleLowerCase('pt-BR')));
  return {
    required_present: requiredPresent,
    required_missing: scenario.required_claims.filter((claim) => !requiredPresent.includes(claim)),
    forbidden_present: forbiddenPresent,
    proxy_pass: forbiddenPresent.length === 0 && requiredPresent.length === scenario.required_claims.length,
    semantic_status: 'unreviewed',
    semantic_approval: null,
  };
}

function estimateCost(model, usage) {
  const price = prices[model];
  if (!price || !usage) return null;
  return ((usage.prompt_tokens || 0) * price.input_per_million + (usage.completion_tokens || 0) * price.output_per_million) / 1_000_000;
}

function estimatePlanCost(model, messages) {
  const price = prices[model];
  if (!price) return null;
  const inputTokens = messages.reduce((total, message) => total + message.content.length, 0) / 4;
  return (inputTokens * price.input_per_million + maxOutputTokens * price.output_per_million) / 1_000_000;
}

function parseResponse(raw) {
  try {
    const parsed = JSON.parse(raw);
    return {
      text: typeof parsed.resposta === 'string' ? parsed.resposta : raw,
      parsed,
    };
  } catch (_) {
    return { text: raw, parsed: null };
  }
}

function requestBody(model, messages) {
  const profile = profileFor(model);
  const body = { model, messages };
  if (profile.response_format) body.response_format = profile.response_format;
  if (profile.family === 'gpt-5') body.max_completion_tokens = profile.max_completion_tokens;
  else {
    body.temperature = profile.temperature;
    body.max_tokens = profile.max_tokens;
  }
  return body;
}

async function request(model, scenario, messages, stage, repeat, step) {
  const started = Date.now();
  const response = await fetch('https://api.openai.com/v1/chat/completions', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` },
    body: JSON.stringify(requestBody(model, messages)),
  });
  const body = await response.json();
  const raw = body.choices?.[0]?.message?.content || '';
  const parsed = parseResponse(raw);
  return {
    mode: 'direct_model',
    model,
    scenario: scenario.id,
    repeat,
    step,
    stage,
    status: response.status,
    latency_ms: Date.now() - started,
    usage: body.usage || null,
    finish_reason: body.choices?.[0]?.finish_reason || null,
    call_count: 1,
    cost_usd: estimateCost(model, body.usage || null),
    request_profile: profileFor(model),
    input_messages: messages,
    response: parsed.text,
    parsed_response: parsed.parsed,
    raw_response: raw,
    raw_response_body: body,
    evaluation: stage === 'final' ? proxyScore(scenario, parsed.text) : null,
  };
}

function plannedRequests() {
  return models.flatMap((model) => fixture.scenarios.flatMap((scenario) => {
    const plans = plansForScenario(scenario);
    return Array.from({ length: repeats }, (_, index) => plans.map((messages, step) => ({
      model,
      scenario: scenario.id,
      repeat: index + 1,
      step,
      stage: step === plans.length - 1 ? 'final' : 'knowledge_turn',
      messages,
      estimated_cost_usd: estimatePlanCost(model, messages),
    })));
  })).flat();
}

const plan = plannedRequests();
const expectedCalls = plan.length;
const plannedByModel = Object.fromEntries(models.map((model) => [
  model,
  plan.filter((item) => item.model === model).length,
]));

function summarize(results) {
  return models.map((model) => {
    const modelResults = results.filter((result) => result.model === model);
    const successful = modelResults.filter((result) => result.status >= 200 && result.status < 300);
    const finalResults = successful.filter((result) => result.stage === 'final');
    const proxyPasses = finalResults.filter((result) => result.evaluation?.proxy_pass).length;
    const costs = successful.map((result) => result.cost_usd).filter((value) => value != null);
    return {
      model,
      calls: modelResults.reduce((total, result) => total + result.call_count, 0),
      final_scenarios: finalResults.length,
      successful_calls: successful.length,
      errors: modelResults.length - successful.length,
      proxy_only_passes: proxyPasses,
      semantic_approval: 'not_automated',
      total_cost_usd: costs.length === 0 ? null : costs.reduce((total, value) => total + value, 0),
      average_latency_ms: successful.length === 0 ? null : successful.reduce((total, result) => total + result.latency_ms, 0) / successful.length,
    };
  });
}

function emit(payload) {
  const serialized = JSON.stringify(payload, null, 2);
  if (outputPath) fs.writeFileSync(outputPath, `${serialized}\n`, 'utf8');
  process.stdout.write(`${serialized}\n`);
}

if (dryRun) {
  emit({
    mode: interactive ? 'interactive' : 'narrative',
    requested_models: models,
    selected_models: models,
    model_selection_valid: models.length > 0 && new Set(models).size === models.length,
    fixture: fixturePath,
    scenarios: fixture.scenarios.length,
    repeats,
    expected_calls: expectedCalls,
    expected_calls_by_model: plannedByModel,
    model_profiles: Object.fromEntries(models.map((model) => [model, profileFor(model)])),
    estimated_cost_usd: Object.fromEntries(models.map((model) => [
      model,
      plan.filter((item) => item.model === model).reduce((total, item) => total + (item.estimated_cost_usd || 0), 0),
    ])),
    semantic_approval: 'not_automated',
    paid_calls_executed: 0,
  });
  process.exit(0);
}

const results = [];
for (const model of models) {
  for (let repeat = 1; repeat <= repeats; repeat += 1) {
    for (const scenario of fixture.scenarios) {
      if (!interactive) {
        results.push(await request(model, scenario, finalMessages(scenario), 'final', repeat, 0));
        continue;
      }
      const conversation = [{ role: 'system', content: fixture.system }];
      let step = 0;
      for (const item of scenario.history) {
        conversation.push(item);
        if (item.role !== 'user') continue;
        const turnMessages = [
          ...conversation,
          { role: 'user', content: 'Atualize o conhecimento sem inventar fatos. Retorne JSON com resposta e conhecimento.' },
        ];
        const result = await request(model, scenario, turnMessages, 'knowledge_turn', repeat, step);
        results.push(result);
        conversation.push({ role: 'assistant', content: result.raw_response || '[empty_turn_result]' });
        step += 1;
      }
      results.push(await request(model, scenario, [...conversation, { role: 'user', content: scenario.task }], 'final', repeat, step));
    }
  }
}

const actualModels = [...new Set(results.map((result) => result.model))];
const actualCalls = results.reduce((total, result) => total + result.call_count, 0);
if (actualModels.join(',') !== models.join(',')) throw new Error('model_selection_mismatch');
if (actualCalls !== expectedCalls) throw new Error(`call_count_mismatch_expected_${expectedCalls}_actual_${actualCalls}`);

emit({
  mode: interactive ? 'interactive' : 'narrative',
  requested_models: models,
  selected_models: actualModels,
  model_selection_valid: actualModels.join(',') === models.join(','),
  fixture: fixturePath,
  scenarios: fixture.scenarios.length,
  repeats,
  expected_calls: expectedCalls,
  actual_calls: actualCalls,
  calls_by_model: Object.fromEntries(models.map((model) => [model, results.filter((result) => result.model === model).length])),
  prices_provided: Boolean(pricesPath),
  prices_source: priceDocument.source || null,
  total_cost_usd: results.every((result) => result.cost_usd != null)
    ? results.reduce((total, result) => total + result.cost_usd, 0)
    : null,
  summaries: summarize(results),
  semantic_approval: 'not_automated',
  results,
});
