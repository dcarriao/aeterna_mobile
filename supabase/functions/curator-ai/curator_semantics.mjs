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
