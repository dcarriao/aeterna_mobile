import fs from 'node:fs';
import assert from 'node:assert/strict';

const args = process.argv.slice(2);
function arg(name, fallback = null) {
  const index = args.indexOf(name);
  return index >= 0 ? args[index + 1] : fallback;
}

const fixturePath = arg('--fixture', 'scripts/fixtures/r216_curator_complete_conversations.json');
const models = (arg('--models') || '').split(',').map((value) => value.trim()).filter(Boolean);
const repeats = Number(arg('--repeats', '1'));
const pricesPath = arg('--prices');
const listModels = args.includes('--list-models');
const apiKey = process.env.OPENAI_API_KEY?.trim();

if (!apiKey) throw new Error('OPENAI_API_KEY=missing');
if (listModels) {
  const response = await fetch('https://api.openai.com/v1/models', {
    headers: { Authorization: `Bearer ${apiKey}` },
  });
  if (!response.ok) throw new Error(`models_${response.status}`);
  const body = await response.json();
  process.stdout.write(`${JSON.stringify(body.data || [], null, 2)}\n`);
  process.exit(0);
}
if (models.length === 0) throw new Error('Pass --models with explicit comma-separated model IDs.');
if (!Number.isInteger(repeats) || repeats < 1) throw new Error('--repeats must be a positive integer.');

const fixture = JSON.parse(fs.readFileSync(fixturePath, 'utf8'));
assert(Array.isArray(fixture.scenarios) && fixture.scenarios.length > 0);
const priceDocument = pricesPath ? JSON.parse(fs.readFileSync(pricesPath, 'utf8')) : {};
const prices = priceDocument.prices || priceDocument;

function messagesFor(scenario) {
  return [
    { role: 'system', content: fixture.system },
    ...scenario.history,
    { role: 'user', content: scenario.task },
  ];
}

function score(scenario, text) {
  const normalized = text.toLocaleLowerCase('pt-BR');
  const required = scenario.required_claims.filter((claim) => normalized.includes(claim.toLocaleLowerCase('pt-BR')));
  const forbidden = scenario.forbidden_claims.filter((claim) => normalized.includes(claim.toLocaleLowerCase('pt-BR')));
  return {
    required_present: required,
    required_missing: scenario.required_claims.filter((claim) => !required.includes(claim)),
    forbidden_present: forbidden,
    factual_proxy: forbidden.length === 0 && required.length === scenario.required_claims.length,
  };
}

function estimateCost(model, usage) {
  const price = prices[model];
  if (!price || !usage) return null;
  return ((usage.prompt_tokens || 0) * price.input_per_million + (usage.completion_tokens || 0) * price.output_per_million) / 1_000_000;
}

async function request(model, scenario) {
  const started = Date.now();
  const response = await fetch('https://api.openai.com/v1/chat/completions', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${apiKey}` },
    body: JSON.stringify({
      model,
      messages: messagesFor(scenario),
      response_format: { type: 'json_object' },
      temperature: 0.2,
      max_tokens: 900,
    }),
  });
  const body = await response.json();
  const raw = body.choices?.[0]?.message?.content || '';
  const responseText = (() => {
    try { return JSON.parse(raw).resposta || ''; } catch (_) { return ''; }
  })();
  const usage = body.usage || null;
  return {
    model,
    scenario: scenario.id,
    status: response.status,
    latency_ms: Date.now() - started,
    usage,
    finish_reason: body.choices?.[0]?.finish_reason || null,
    call_count: 1,
    cost_usd: estimateCost(model, usage),
    score: score(scenario, responseText),
    response: responseText,
    raw_response: raw,
  };
}

const results = [];
for (const model of models) {
  for (let repeat = 1; repeat <= repeats; repeat++) {
    for (const scenario of fixture.scenarios) {
      const result = await request(model, scenario);
      result.repeat = repeat;
      results.push(result);
    }
  }
}

const summaries = models.map((model) => {
  const modelResults = results.filter((result) => result.model === model);
  const successful = modelResults.filter((result) => result.status >= 200 && result.status < 300);
  const costs = successful.map((result) => result.cost_usd).filter((value) => value != null);
  const factual = successful.filter((result) => result.score.factual_proxy).length;
  return {
    model,
    calls: modelResults.reduce((total, result) => total + result.call_count, 0),
    scenarios: modelResults.length,
    successful: successful.length,
    errors: modelResults.length - successful.length,
    factual_proxy_passes: factual,
    factual_proxy_rate: successful.length === 0 ? null : factual / successful.length,
    total_cost_usd: costs.length === 0 ? null : costs.reduce((total, value) => total + value, 0),
    average_latency_ms: successful.length === 0
      ? null
      : successful.reduce((total, result) => total + result.latency_ms, 0) / successful.length,
  };
});

process.stdout.write(`${JSON.stringify({
  fixture: fixturePath,
  models,
  repeats,
  prices_provided: Boolean(pricesPath),
  prices_source: priceDocument.source || null,
  total_calls: results.reduce((total, result) => total + result.call_count, 0),
  total_cost_usd: results.every((result) => result.cost_usd != null)
    ? results.reduce((total, result) => total + result.cost_usd, 0)
    : null,
  summaries,
  results,
}, null, 2)}\n`);
