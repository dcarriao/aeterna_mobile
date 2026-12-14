function text(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function proposalFact(value) {
  const direct = text(value);
  if (direct) return direct;
  if (!value || typeof value !== 'object' || Array.isArray(value)) return '';
  const proposal = value;
  const fact = text(proposal.fact) || text(proposal.texto) || text(proposal.acontecimento) || text(proposal.descricao);
  if (!fact) return '';
  const year = text(proposal.ano) || text(proposal.year);
  return year && !fact.includes(year) ? `${fact} (${year})` : fact;
}

export function parseSessionResponse(raw, narrativeMode = false) {
  try {
    const parsed = JSON.parse(raw);
    return {
      response: text(parsed.resposta) || (narrativeMode ? '' : raw),
      fact: proposalFact(parsed.proposta_biografica),
      knowledge: parsed.conhecimento && typeof parsed.conhecimento === 'object'
        ? parsed.conhecimento
        : null,
      evidencias: text(parsed.evidencias) || null,
      fontes: Array.isArray(parsed.fontes) ? parsed.fontes : [],
      perguntas: Array.isArray(parsed.perguntas_complementares) ? parsed.perguntas_complementares : [],
      lacunas: Array.isArray(parsed.lacunas) ? parsed.lacunas : [],
      duplicidades: Array.isArray(parsed.duplicidades) ? parsed.duplicidades : [],
      contradicoes: Array.isArray(parsed.contradicoes) ? parsed.contradicoes : [],
    };
  } catch {
    return {
      response: raw,
      fact: '',
      knowledge: null,
      evidencias: null,
      fontes: [],
      perguntas: [],
      lacunas: [],
      duplicidades: [],
      contradicoes: [],
    };
  }
}

export function mergeKnowledge(previous, incoming) {
  if (!incoming || typeof incoming !== 'object' || Array.isArray(incoming)) return null;
  const next = incoming;
  if (Object.keys(next).length === 0) return null;
  const base = previous && typeof previous === 'object' && !Array.isArray(previous)
    ? { ...previous }
    : {};

  for (const [key, value] of Object.entries(next)) {
    if (value === null || value === undefined) continue;
    if (Array.isArray(value)) {
      if (value.length === 0) continue;
      const existing = Array.isArray(base[key]) ? base[key] : [];
      base[key] = [...existing, ...value];
      continue;
    }
    if (typeof value === 'object') {
      if (Object.keys(value).length === 0) continue;
      base[key] = {
        ...(typeof base[key] === 'object' && base[key] !== null ? base[key] : {}),
        ...value,
      };
      continue;
    }
    if (String(value).trim()) base[key] = value;
  }

  const corrections = Array.isArray(next.correcoes) ? next.correcoes : [];
  if (corrections.length > 0 && Array.isArray(base.fatos)) {
    const facts = [...base.fatos];
    for (const correction of corrections) {
      if (!correction || typeof correction !== 'object') continue;
      const remove = text(correction.remove);
      const replacement = text(correction.substitui);
      if (remove) base.fatos = facts.filter((fact) => !text(fact).includes(remove));
      if (replacement) {
        const currentFacts = Array.isArray(base.fatos) ? base.fatos : [];
        base.fatos = [...currentFacts, replacement];
      }
    }
  }
  return Object.keys(base).length > 0 ? base : null;
}

export function sessionContextValue(context) {
  const session = (context.session ?? {});
  try {
    const value = JSON.parse(text(session.contexto_atual));
    return value && typeof value === 'object' && !Array.isArray(value) ? value : null;
  } catch (_) {
    return null;
  }
}

export function accumulatedKnowledge(context, persisted = []) {
  let knowledge = sessionContextValue(context) || {};
  const approved = context?.memorial_context?.conhecimento_biografico_aprovado;
  if (Array.isArray(approved) && approved.length > 0) {
    knowledge = mergeKnowledge(knowledge, { fontes_aprovadas: approved }) || knowledge;
  }
  for (const item of persisted) {
    if (text(item?.role) !== 'assistant') continue;
    const parsed = parseSessionResponse(text(item?.conteudo), false);
    if (parsed.knowledge) knowledge = mergeKnowledge(knowledge, parsed.knowledge) || knowledge;
  }
  return knowledge;
}

function normalized(value) {
  return text(value).toLocaleLowerCase('pt-BR').replace(/\s+/g, ' ');
}

function hasRelevantKnowledge(value, original) {
  if (typeof value === 'string') {
    const candidate = normalized(value);
    return candidate.length > 0 && !normalized(original).includes(candidate);
  }
  if (Array.isArray(value)) return value.some((item) => hasRelevantKnowledge(item, original));
  if (!value || typeof value !== 'object') return false;
  return Object.entries(value).some(([key, item]) => {
    if (key === 'perspectiva' || key === 'perspectiva_narrativa' || key === 'correcoes' || key === 'instrucoes_editoriais') return false;
    return hasRelevantKnowledge(item, original);
  });
}

function perspectiveNeedsTransformation(original, perspective) {
  const value = normalized(perspective);
  if (!value || value === 'nao_informada') return false;
  const firstPerson = /\b(eu|meu|minha|meus|minhas|comigo|me)\b/u.test(normalized(original));
  if (value.includes('primeira')) return !firstPerson;
  if (value.includes('terceira')) return firstPerson;
  return true;
}

export function preservableOriginalNarrative(context, persisted = []) {
  const session = context?.session && typeof context.session === 'object' ? context.session : {};
  const original = text(session.contexto_inicial);
  if (!original) return null;

  const semantic = context?.memorial_context?.contrato_semantico;
  const contrato = semantic && typeof semantic === 'object' ? semantic : {};
  if (text(contrato.instrucoes_editoriais)) return null;
  if (Array.isArray(contrato.correcoes_factuais) && contrato.correcoes_factuais.length > 0) return null;
  if (perspectiveNeedsTransformation(original, contrato.perspectiva_narrativa)) return null;

  let currentKnowledge = {};
  try {
    const parsed = JSON.parse(text(session.contexto_atual));
    if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) currentKnowledge = parsed;
  } catch (_) {}
  if (hasRelevantKnowledge(currentKnowledge, original)) return null;

  const extraHumanMessage = persisted.some((item) => {
    if (text(item?.role) !== 'user') return false;
    const content = text(item?.conteudo);
    return content.length > 0 && content !== '[GERAR_NARRATIVA]' && normalized(content) !== normalized(original);
  });
  if (extraHumanMessage) return null;

  return original;
}
