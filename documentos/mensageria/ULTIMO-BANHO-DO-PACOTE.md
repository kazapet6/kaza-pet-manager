# Último banho do pacote — sem serviço fixo

Branch: `feature/ultimo-banho-do-pacote` (a partir de `homologacao`). **Nada aplicado em produção ou no HML.**
Migration em rascunho: `supabase/candidatas/ultimo_banho_do_pacote_20261209.sql` (e `_rollback.sql`).
Modelo Meta (não alterado): `kaza_editor_ceb3745c83fe401a9f7c139ae45deb99`, ID 1463219435791929, pt_BR, janela 08:00–19:00.

## Regra final
1. Só conta atendimento que gastou uma **sessão contratada do pacote** (crédito do ciclo). Serviço avulso/extra não tem crédito: **não dispara e não atrapalha**.
2. "Último" = o atendimento **concluído** depois do qual **não resta nenhuma sessão contratada pendente** no ciclo, de **qualquer serviço** (máquina, tesoura, bebê...).
3. Cancelado ou não concluído não conta (a sessão volta a ficar pendente).
4. **Um evento por ciclo.** Reabrir e concluir de novo não reenvia.
5. O campo "Serviço de banho" **sai da tela** para esta mensagem; vale o texto fixo "Vale para o último atendimento contratado dentro do pacote". Valor antigo salvo é ignorado. (O Resumo do uso do pacote continua com o campo.)
6. Variáveis do texto aprovado (6): tutor, pet, pacote, banhos realizados, total, restantes. Todas vêm do resumo do ciclo. Nada inventado.

## O que muda no banco (rascunho, não aplicado)
- Função nova `whatsapp_snapshot_ultimo_do_pacote(ciclo, atendimento)`: conta o ciclo inteiro.
- 5 funções recriadas só nos trechos do último banho: `registrar_ultimo_banho_validado`, `capturar_ultimo_banho`, `admin_automacoes` (só o Resumo exige serviço), `ativar_modelo_verificado` (idem), `outbox_transicao` (conferência na hora do envio, sem serviço fixo).
- Sem mudar tabelas, sem apagar dados, sem ativar regra. Tem guarda: só roda se as funções estiverem como na versão homologada. Tem rollback.

## Decisões que tomei
- **Sessão perdida** não entra no total nem conta como pendente (evita "3 de 4, restam 0"). Sessão "aguardando decisão" ou "revisão legado" **conta como pendente** (mais seguro: não manda cedo).
- **Resumo não foi alterado.** Mas, como antes, no último banho o resumo dá lugar à mensagem de último banho (se a regra do último banho estiver ativa). Antes isso só valia se o serviço coincidisse; agora vale para qualquer serviço.
- Não usei data nem dado novo no evento: só o que o resumo do ciclo já tem.
- Reaproveitei o padrão dos eventos de pacote (evento único por ciclo, regra ativa e validada, janela 08–19h, validade de 24 h).

## Riscos
- **Último banho não dispara se a última sessão for "perdida" depois** (não há nova conclusão para disparar). Tratar à mão.
- **Dois avisos no último atendimento** se Resumo e Último banho estiverem ligados: o sistema escolhe o Último banho; conferir no teste.
- Se a regra de Último banho já tiver serviço salvo, ele é ignorado (fica gravado, sem efeito).
- Só foi testado em ensaio desfeito no HML e na regra em TypeScript; o disparo de ponta a ponta ainda precisa do passo a passo abaixo.

## Testes feitos
- `npm run test:ultimo-banho` (em `frontend/`): máquina, tesoura, misto, avulso, cancelado, duplicado, ainda restam sessões, perdida, variáveis e texto final do modelo aprovado, e conferência do SQL (sem serviço fixo, sem ativar regra).
- Ensaio no HML **desfeito** (a migration foi aplicada e desfeita na mesma transação): guardas passaram; em 10 pares ciclo/atendimento reais de teste, o resultado bateu com uma conta independente (0 divergências). Conferido depois: HML ficou como estava.

## Passo a passo de teste em HML (só com o "sim" do dono)
1. Aplicar `ultimo_banho_do_pacote_20261209.sql` no HML. Se algo estranho, aplicar o `_rollback.sql`.
2. No HML, Avançado → Automações → Último banho do pacote: **não deve haver campo "Serviço de banho"**; deve aparecer o texto fixo.
3. Vincular o modelo (`kaza_editor_ceb3745c...`, ID 1463219435791929) e ativar. Usar só número de teste.
4. Criar cliente de teste (com consentimento) e pacote **misto** (ex.: 1 máquina + 1 tesoura), pago, âncora confirmada.
5. Concluir a 1ª sessão: **não** deve sair mensagem de último banho.
6. Criar um **serviço avulso** para o mesmo pet e concluir: **não** deve sair nada.
7. Concluir a última sessão (de outro serviço): deve sair **uma** mensagem, "3 de 3"/"2 de 2", restantes 0, dentro de 08–19h.
8. Reabrir e concluir de novo: **não** reenvia.
9. Desativar a regra ao final.

## Registro de aplicação
- **09/12/2026: migration aplicada só no HML** (`jgtctzqieyorhvqxjbpk`), nome no HML: `ultimo_banho_do_pacote_sem_servico_fixo`. Conteúdo igual a `supabase/candidatas/ultimo_banho_do_pacote_20261209.sql`.
- Conferido depois: função nova existe, funções antigas sem serviço fixo, **nenhuma regra de último banho criada ou ativa**.
- **Produção: NÃO aplicada.** Só com o "sim" do dono, depois do teste no HML.
- Desfazer no HML: aplicar `ultimo_banho_do_pacote_20261209_rollback.sql`.
- Teste de ponta a ponta no HML (passos 2 a 9): pendente.
- **09/12/2026: aplicada em produção em 3 partes (pelo Claude), nenhuma regra de Último banho criada.**

## Correção da contagem (09/12/2026, rascunho, NÃO aplicado)
Branch `feature/ultimo-banho-contagem`. Problema: a função `whatsapp_snapshot_ultimo_do_pacote` contava todos os créditos do ciclo como "banho", inclusive extras. Um pacote com 2 Banho + 1 Hidratação saía "3 de 3" em vez de "2 de 2".

**Regra nova**
- **Números da mensagem** (total, utilizados, restantes): só serviços de banho.
- **Gatilho**: continua olhando todos os créditos do ciclo (nenhum pendente). O último atendimento do pacote, de qualquer serviço, é quem dispara.
- Ciclo sem nenhum crédito de banho (só extras): não envia.
- Crédito perdido não conta. Um evento por ciclo continua valendo. O Resumo não foi tocado. Texto de modelo da Meta não foi tocado. A regra de Último banho continua desligada em produção (1 regra, 0 ativa; conferido só com leitura).

**Como o sistema decide o que é "banho"**
Não existe coluna de categoria em `public.servicos`. Foi criada uma lista única, a tabela `mensageria_interna.whatsapp_servicos_banho` (só o id do serviço), preenchida com: Banho, Banho e tosa bebê, Banho e tosa na maquina, Banho e tosa na tesoura. Serviço novo: inserir uma linha nessa tabela, e só nela. Nenhum dado é apagado.

**Arquivos**: `supabase/candidatas/ultimo_banho_contagem_20261209.sql` (+ `_rollback.sql`), modelo e teste em `supabase/functions/_shared/whatsapp-eventos/ultimoBanhoContagem.ts` e `testesUltimoBanhoContagem.ts` (`npm run test:ultimo-banho-contagem`, na pasta `frontend`).

**Testado**
- Local: caso real, só banhos, banho + extra na mesma visita, extra em visita separada, pacote só de extras, perdido, duplicado, serviço novo.
- Produção, só leitura, ciclo `d1e945df…` (contrato `f8e9686b…`): 3 créditos (2 Banho + 1 Hidratação) → **2 de 2, restantes 0**.
- HML, em transação desfeita: tabela e função criam e rodam sem erro.

**Risco principal**: serviço de banho novo que não entrar na lista conta como extra. Se o pacote só tiver esse serviço, a mensagem não sai (falha no lado seguro). Outro ponto: com extra em visita separada depois dos banhos, a mensagem sai só no último extra.

**Para aplicar (depois do "sim")**: aplicar o SQL no HML, testar com número de teste (passos do início deste documento), só depois produção. Desfazer: `ultimo_banho_contagem_20261209_rollback.sql`.
