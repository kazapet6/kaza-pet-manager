# Último banho do pacote — sem serviço fixo

**ATUALIZADO 10/12/2026:** a regra **ULTIMO_BANHO_PACOTE está LIGADA em produção desde 09/12/2026 17:34 UTC** e a contagem só de banhos já está aplicada. (O texto abaixo, de 09/12, falava em rascunho/desligada: está superado.)
Branch de origem: `feature/ultimo-banho-do-pacote`.
Migration em rascunho: `supabase/candidatas/ultimo_banho_do_pacote_20261209.sql` (e `_rollback.sql`).
Modelo Meta (não alterado): `kaza_editor_ceb3745c83fe401a9f7c139ae45deb99`, ID 1463219435791929, pt_BR, janela 08:00–19:00.

## Regra final
1. Só conta atendimento que gastou uma **sessão contratada do pacote** (crédito do ciclo). Serviço avulso/extra não tem crédito: **não dispara e não atrapalha**.
2. "Último" = o atendimento **concluído** depois do qual **não resta nenhuma sessão contratada pendente** no ciclo, de **qualquer serviço** (máquina, tesoura, bebê...).
3. Cancelado ou não concluído não conta (a sessão volta a ficar pendente).
4. **Um evento por ciclo.** Reabrir e concluir de novo não reenvia.
5. O campo "Serviço de banho" **sai da tela** para esta mensagem; vale o texto fixo "Vale para o último atendimento contratado dentro do pacote". Valor antigo salvo é ignorado. (O Resumo do uso do pacote continua com o campo.)
6. Variáveis do texto aprovado (6): tutor, pet, pacote, banhos realizados, total, restantes. Todas vêm do resumo do ciclo. Nada inventado.

## O que muda no banco (aplicado em produção em 09/12/2026)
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

## Estado atual (10/12/2026) — contagem só de banhos
- Em produção a regra **ULTIMO_BANHO_PACOTE está ligada** (desde 09/12/2026 17:34 UTC) e a contagem de "banhos do pacote" considera **somente** os serviços da tabela `mensageria_interna.whatsapp_servicos_banho`: Banho, Banho e tosa bebê, Banho e tosa na maquina, Banho e tosa na tesoura.
- Os demais serviços do pacote (ex.: Tosa na tesoura como adicional) contam como **extras**.
- **ATENÇÃO — serviço de banho novo:** inserir o id dele em `mensageria_interna.whatsapp_servicos_banho`, senão ele passa a contar como extra e o aviso de último banho pode sair errado.
- Definição atual registrada em `supabase/recovered/production/ultimo_banho_contagem_so_banhos_20261209.sql`.
