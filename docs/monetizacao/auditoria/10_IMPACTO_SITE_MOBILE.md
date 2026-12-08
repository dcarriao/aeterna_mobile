# 10 — Impacto site ↔ mobile

```text
AUDITORIA DO SITE BLOQUEADA — REPOSITÓRIO NÃO DISPONÍVEL
```

Workspace auditado: `D:\aeterna_mobile` apenas.  
Referência de paridade (não substitui auditoria do código Streamlit): `docs/parity-mobile-site.md`.

---

## O que já se sabe (sem abrir o site)

| Fato | Evidência | Confiança |
|------|-----------|-----------|
| Mesmo projeto Supabase `zfpvfljmnlgsqiqdxmka` | AGENTS.md; parity doc; URL default no Dart | ALTA |
| Mesmo Storage esperado | parity + arquitetura produto | MÉDIA (site não verificado) |
| Regras de ownership alinhadas **como meta** | parity-mobile-site.md | ALTA (doc); implementação site TBD |
| Secrets OpenAI / service_role no site, não no git mobile | AGENTS.md | ALTA |

**Não supor** que o site usa as mesmas funções Dart (`PessoaRepository`, paths `usuario_*/app_mobile/`).

---

## O que obrigatoriamente precisa ser auditado no site antes de implementar monetização

1. **Uploads** — buckets, paths, MIME, tamanho, service_role vs anon.  
2. **Exclusões** — memórias, memoriais, conta, Storage.  
3. **Acesso ao plano** — se já existe UI/tabela `planos`/`interesses_planos`.  
4. **Estado da assinatura** — qualquer billing web.  
5. **Espaço compartilhado** — convites de plano (≠ convites familiares atuais).  
6. **Avisos de limite** — UX web.  
7. **Modo de Preservação** — listagens filtradas por visível/preservado.  
8. **Freeze** — login web + restauração.  
9. **Exclusão de conta** — fluxo LGPD web.  
10. **Importação/exportação `.etr`**.  
11. **Auth** — SHA hash vs Supabase Auth vs legado `usuarios`.  
12. **Escrita de `ultimo_acesso`**.  
13. **RLS efetivo** usado pelo client Python.

---

## Implicações de DB/Storage compartilhados

- Qualquer tabela de planos/espaços/consumo será **visível aos dois clientes**.  
- Quota deve ser enforced **server-side**; senão o cliente menos restrito burla.  
- Path conventions diferentes entre site e mobile quebram medição por prefixo — M.2 precisa inventário unificado.  
- Modo Preservação / Freeze alteram leituras em ambos.

---

## Mobile-only (não espelhar cegamente no site)

- Share Extension / Android share / App Group.  
- Push FCM/APNs / `push_dispositivos`.  
- Curador proativo com `photo_manager` (galeria device).  
- Biometria local.

---

## Próximo passo de desbloqueio

Obter path do repositório Streamlit (ou snapshot) e repetir seções 02–09 lá, gerando adendo `10b_AUDITORIA_SITE.md` (fora do escopo M.0 se repo continuar ausente).
