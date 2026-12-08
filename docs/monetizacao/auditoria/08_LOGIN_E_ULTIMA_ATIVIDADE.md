# 08 — Login e última atividade

Objetivo futuro: detectar `usuário sem atividade há mais de um ano` para Freeze — **sem implementar Freeze agora**.

---

## O que existe hoje

### Login mobile

```text
Conclusão: Login grava sessão local (SharedPreferences) e seta PessoaRepository.usuarioId; não escreve ultimo_acesso em pessoas nem usuarios.
Evidência: login_screen._entrar; autenticarUsuario (só SELECT + compare hash / Auth fallback)
Arquivo: lib/screens/login_screen.dart; lib/models/pessoa.dart
Confiança: ALTA
Limitação: Site = NÃO DETERMINADO
```

### Sessão persistente / login silencioso

- `is_logged_in` + `session_pessoa_id` restaurados em `main._carregarSessao`.
- Usuário pode permanecer “ativo” no device **sem novo login** por tempo indefinido.
- Biometria relê senha localmente (fluxo em login_screen) — ainda assim sem write de atividade no DB.

```text
Conclusão: last_sign_in_at do Supabase Auth (quando existir auth_user_id) NÃO cobre contas só-hash nem sessões SharedPreferences sem Auth.
Evidência: dual auth; session prefs
Confiança: ALTA
```

### `usuarios.ultimo_acesso`

- Coluna no schema legado.
- **Zero** reads/writes em `lib/`.
- Uso no site: NÃO DETERMINADO.

### `push_dispositivos.last_seen_at`

```text
Conclusão: Atualizado no RPC upsert_push_dispositivo quando o token é salvo (login, restore sessão, refresh token) — não é heartbeat periódico.
Evidência: supabase/s92_push_notifications.sql; push_notification_service._salvarToken
Arquivo: lib/services/push_notification_service.dart
Confiança: ALTA
Limitação: Usuário sem push / logout sem desativar → sinal fraco ou stale.
```

### Logout

- Limpa prefs; **não** chama `desativarDispositivoAtual`.
- Token pode continuar `ativo=true` com `last_seen_at` antigo.

---

## Eventos que poderiam representar atividade real (futuro)

| Evento | Existe hoje? | Bom para Freeze? |
|--------|--------------|------------------|
| Login explícito | Sim (sem timestamp DB) | Sim, se gravado |
| Restore sessão | Sim | Fraco (automático) |
| Upload mídia | Sim | Forte |
| Criar/editar memória | Sim | Forte |
| Abertura app (lifecycle resumed) | Sim no main | Médio (precisa gravar) |
| Push last_seen | Parcial | Fraco sozinho |
| Auth last_sign_in_at | Só subset Auth | Insuficiente sozinho |

---

## Recomendação conceitual (não implementar)

1. Coluna ou tabela `pessoas.last_activity_at` (ou `account_activity`) atualizada em **ações significativas** (login explícito, create/update conteúdo, upload) — mobile **e** site.
2. Não usar só `last_sign_in_at`.
3. Não tratar restore de SharedPreferences como atividade humana sem critério.
4. Freeze (>365 dias) só após política de produto + job server-side com evidência auditável.
5. Contas `freeze` ≠ plano comercial (estados ortogonais — ver `12_`).

```text
Conclusão: Hoje NÃO há registro confiável de “sem atividade há >1 ano” no mobile.
Evidência: ausência de writes de ultimo_acesso; only push last_seen incidental
Confiança: ALTA
Limitação: Produção/site podem ter jobs não versionados neste repo — NÃO DETERMINADO.
```
