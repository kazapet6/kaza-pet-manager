# Financeiro V1.0 — F10: checkpoint de homologação candidata
**Status: NÃO LIBERAR PARA PRODUÇÃO.** Desenvolvimento avançou da F04 à F10 na branch exclusiva, mas o módulo ainda não é operacional completo. Não houve merge, deploy, publicação de Edge Function, alteração de segredo, ativação de cron, migração em produção ou envio de cobrança. Nenhum pagamento anterior à abertura foi importado.

## Evidências verificadas
Regressão SQL em PostgreSQL 17.11 HML, referência de código 0f7692b99ab81788ee4007a675191101808a5955, em transações independentes com rollback:
| Etapa | Cenários | Resultado |
|---|---:|---|
| F01 | 22 | PASS |
| F02 | 14 | PASS |
| F03 | 27 | PASS |
| F04 | 10 | PASS |
| F05 | 17 | PASS |
| F06 | 10 | PASS |
| F07 | 10 | PASS |
| F08 | 9 | PASS |
| F09 | 10 | PASS |
| Total | 129 | PASS |
F01 executada com DDL F01–F07 para testar ACL antes da fachada de leitura; F02–F09 com DDL final F01–F09. Todas as transações foram revertidas. Checagem posterior nos dois projetos confirmou ausência do schema financeiro_interno, RPCs de painel/recibo e triggers F02. F08/F09 testam o papel PostgreSQL authenticated real com JWT simulado e ACL de acesso direto; não equivalem a login HTTP real. F04, F05 e F07 tiveram falhas iniciais de alias/fixture corrigidas e regressão final passou. F08 domínio TypeScript: 18 verificações executadas com Node 22.16.0; typecheck isolado com TypeScript 5.8.3 passou; hashes Git conferidos: painel.ts 4043286389f4a95d6b003f6e45cb63df4854bb3e e testesPainel.ts 0649be63b6c434cac656393255376494b13ce7d7. F01 domínio: 27 verificações registradas anteriormente, não reexecutadas nesta rodada. Build integral React, testes de interface e concorrência real de duas conexões NÃO executados.

## Entregas e lacunas
| Fase | Implementação candidata | Pendente obrigatório |
|---|---|---|
| F04 | Adaptadores privados de obrigação por atendimento concluído/adicional/ciclo; captura vinculada uma única vez; avaliação de dívida por tutor; falta/cancelamento não reconhecem serviço. | Ligar às RPCs de conclusão, venda, renovação, pagamento e cancelamento em transação única, com autorização e ordem global de locks. Testar dívida avulsa nova real; tratar adiantamentos, recebimentos após corte referentes a ciclos antigos, valores mistos legados, pagamentos de cartão capturados e obrigação/recebimento na mesma transação. Integrar retomada de renovação, aviso na Agenda e bloquear nova venda sem usar check-then-act. Não há gates ativos. |
| F05 | Fornecedores, categorias, despesas e obrigações, pagamentos parciais, parcelamento com centavos exatos, recorrências mensais/anuais por geração idempotente. | Interface de cadastro/edição e histórico, anexos privados, cancelamento/revisão de série e despesa, cron idempotente com monitoramento, despesa paga antecipadamente e critérios de competência distintos de vencimento. Não há cron ativo. |
| F06 | Cartão com taxa por vigência/modalidade, bruto/taxa/líquido, ajuste justificado, saldo gerencial imediato, conciliação exata, aportes/retiradas. | Adaptador F04 ainda não aceita cartões; conciliação divergente/parcelada e ajuste de taxa posterior exigem fluxo específico. Política de saldo negativo não aprovada; saldo inicial deve ser datado na abertura. Transferência e carteira real não integradas. |
| F07 | Solicitação/prova de aprovação de uso único, desconto/perdão de avulso, estorno simples compensatório, fechamento e reabertura. | Verificação REAL de senha/PIN administrativa no backend com limitação de tentativas, vincular prova a sessão e intenção, não aceitar prova do frontend. Estornos com cartão, crédito, contrato, captura comercial ou despesa, devoluções, cancelamento proporcional de pacote e descontos em pacote precisam de implementação integrada. Nenhum ajuste operacional liberado. |
| F08 | Painel gerencial somente leitura com período, caixa, contas, despesas, categorias e DRE parcial; RPC invoker com permissão; centavos exatos via BigInt. Flag VITE_FINANCEIRO_HML_LEITURA e URL HML exata no App. | Build completa, teste visual/desktop/tablet e fluxo de permissão real, páginas transacionais de recebimentos, contas a receber, despesas, contas a pagar, extratos, configurações e relatórios/exportações. Reconhecimento de receita diferida por consumo, ajustes e conciliação ainda pendentes; DRE não definitiva. |
| F09 | Recibo digital JSON de leitura autorizada sem contato/CPF/endereço; simulação matemática de juros/multa; rascunho e prévia consolidada de cobrança, inativa por constraint. | PDF e Storage privado, compartilhamento WhatsApp autorizado, aprovação legal/comercial de percentuais e régua, encargos contabilizados com base temporal correta, outbox com idempotência, consentimento atual, template aprovado, horários, trava por episódio, revalidação e teste de não envio após quitação. Nada de envio habilitado. |
| F10 | Regressão de 129 cenários e executor restrito a HML. | Homologação ponta a ponta, testes de concorrência real, recuperação/backup, revisão de segurança e advisors, bootstrap de contas e permissões, migrations formais, teste de upgrade de schema, plano de rollback e autorização de implantação. F10 NÃO concluída. |

## Decisões técnicas
- Recebimentos históricos não entram no Financeiro novo; preservados os estados comerciais e todos os pagamentos legados.
- Abertura imutável na ativação, saldo inicial manual; operações retroativas anteriores à abertura em revisão, nunca importadas automaticamente.
- F05 recorrências fixas são geradas sem baixa automática; variáveis continuam manuais.
- Pagamentos de cartão reconhecem líquido como gerencial disponível no registro, sem confundir com saldo bancário confirmado.
- Fechamento só cobre períodos encerrados anteriores ao dia atual nesta candidata; reabertura exige prova administrativa e motivo. Validar fechamento do próprio dia na homologação.
- Autorizações administrativas sintéticas dos testes não representam senha validada e não podem ser usadas em ambiente real.
- Rascunho de cobrança e simulação de juros não constituem configuração aprovada ou lançamento. Nenhum percentual ativo e régua ainda não aprovada.
- SQL candidato fora de supabase/migrations; não aplicar automaticamente. Somente duas fachadas de leitura previstas em F08/F09. Todas as funções de escrita privadas, sem grants diretos de API.
- A única alteração em arquivo de aplicação existente é o App.tsx, com import do painel e flag HML; nenhuma mudança de fluxo comercial ou worker.
- Teste reproduzível em scripts/financeiro-homologacao.mjs: requer psql e URL HML protegida, aceita só projeto HML exato, usa ON_ERROR_STOP e rollback por suíte. O executor em si não foi executado com psql, que não estava disponível; as consultas equivalentes foram executadas via conector Supabase.

## Gate de liberação
1. Completar F04 transacional antes de qualquer acesso de escrita real e impedir registro duplo entre captura e motor.
2. Completar operações restantes de F05–F09, revisar permissões, senha real e proteção contra acesso indevido.
3. Executar build, testes das suítes comerciais existentes, duas sessões concorrentes (mesma dívida, mesma chave, mesma carteira, recorrências, fechamento), testes de UI e HTTP autenticado.
4. Homologar com dados exclusivamente sintéticos em ambiente isolado; conciliar livro, sublivros e estados comerciais; teste de restauração.
5. Criar migrations oficiais e plano de reversão. Abertura/configuração explícita somente após aprovação; cobranças continuam inativas até autorização específica.
