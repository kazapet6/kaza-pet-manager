# KAZA PET MANAGER — Financeiro V1.0
Especificação aprovada pelo proprietário em 03/12/2026. F01 iniciada sob autorização de desenvolvimento em branch exclusiva; **produção proibida antes da homologação e autorização**.

## Regras aprovadas (fonte: quatro rodadas de definição)
| ID | Regra |
|---|---|
| RF01 | Entrega de pet sem pagamento permitida; gerar dívida do serviço avulso concluído. |
| RF02 | Serviço avulso em atraso a partir do dia seguinte à conclusão. |
| RF03 | Somente dívidas geradas pelo sistema; sem cadastro manual de dívidas legadas externas. |
| RF04 | Quitação manual por seleção ou automática pelas mais antigas. |
| RF05 | Cartão: registrar valor bruto, taxa e valor líquido. |
| RF06 | Fechamento opcional. |
| RF07 | Excedente de pagamento vira crédito financeiro. |
| RF08 | Exigir quitação das dívidas anteriores para renovar pacote. |
| RF09 | Permitir saldo inicial por conta. |
| RF10 | Taxas por modalidade configuráveis e ajustáveis manualmente. |
| RF11 | Despesas aceitam pagamento parcial. |
| RF12 | Despesas recorrentes: gerar vencimentos automaticamente, pagar manualmente. |
| RF13 | Estorno exige senha administrativa e justificativa. |
| RF14 | Retirada do proprietário separada das despesas operacionais. |
| RF15 | Lançamentos retroativos com data efetiva e auditoria. |
| RF16 | Perguntar ao operador se deseja utilizar crédito financeiro. |
| RF17 | Bloqueio de renovação abrange todos os pets do tutor devedor. |
| RF18 | Permitir novos agendamentos avulsos de devedores, com aviso. |
| RF19 | Cancelamento de atendimento pago: escolher crédito ou devolução. |
| RF20 | Desconto manual: senha administrativa e justificativa. |
| RF21 | Todos os recebimentos imediatamente disponíveis no saldo gerencial; conciliação e liquidação bancária separadas. |
| RF22 | Permissões configuráveis por funcionário, restritas por padrão. |
| RF23 | Despesas variáveis recorrentes cadastradas manualmente. |
| RF24 | Recibo digital compartilhável pelo WhatsApp. |
| RF25 | Cancelamento de pacote: saldo proporcional por item contratado, crédito ou devolução mediante aprovação administrativa. |
| RF26 | Falta não gera dívida pelo serviço não realizado. |
| RF27 | Suspender renovação automática por dívida e retomar após quitação, sem duplicar ciclos. |
| RF28 | Bloquear nova venda de pacote para cliente devedor até quitação das dívidas anteriores. |
| RF29 | Juros e multas configuráveis; inicialmente zerados, sujeitos a validação legal e comunicação adequada. |
| RF30 | Crédito financeiro sem expiração. |
| RF31 | Perdão de dívida com senha administrativa e justificativa. |
| RF32 | Cadastro próprio de fornecedores com histórico. |
| RF33 | Despesas futuras no contas a pagar e projeção de caixa. |
| RF34 | Reabrir período fechado com senha administrativa e justificativa. |
| RF35 | Cobrança automática WhatsApp após aprovação da régua, textos, horários e condições. |

Regras existentes preservadas: pacote exige quitação integral antes do primeiro atendimento; cada ciclo pago contabilizado uma única vez; adicionais separados; datas efetivas dos recebimentos; PIX QR na entrega conforme política comercial. Agendamentos futuros não são inadimplência. Crédito financeiro não é crédito de banho. Valores excedentes são passivos perante o cliente e não receita novamente quando utilizados. Transferências, aportes e retiradas não são receitas/despesas operacionais. Cancelamento de falta não gera receita de serviço não realizado; eventuais taxas independentes já previstas comercialmente não são redefinidas nesta fase.

## F01 — fundação entregue nesta branch
- Schema privado `financeiro_interno` com escopos empresa/unidade, permissões por usuário e ação, contas classificadas, cabeçalhos de lançamentos, partidas e auditoria.
- Valores monetários em centavos inteiros, montante positivo por partida, agregado numeric; datas efetivas em America/Sao_Paulo. Limite por partida R$ 10 bilhões (decisão técnica, não limite comercial).
- Livro por partidas dobradas: débito e crédito devem totalizar o mesmo valor. Constraints diferidas conferem quantidade e equilíbrio no commit. FK composta impede mistura de escopos. Histórico de lançamentos, partidas e auditoria não aceita UPDATE ou DELETE.
- Núcleo F01 aceita apenas saldo inicial e transferências entre contas disponíveis. Saldo inicial usa contrapartida patrimonial, admite positivo ou negativo e é único por conta, antes de outras movimentações. Transferência não altera receita/despesa. Não existe política de bloqueio de saldo negativo aprovada; a F01 não bloqueia transferências por falta de saldo. Confirmar regra antes da interface operacional F06.
- Idempotência por escopo e UUID; intenção divergente com mesma chave é recusada. Origem única por escopo/tipo. Bloqueio pessimista no escopo serializa as operações autorizadas e alterações de permissão. Testes reais simultâneos de duas conexões ainda necessários.
- Funções privadas com search_path vazio, verificação auth.uid, papel interno em app_metadata e no Auth, usuário vigente e concessão explícita no escopo. RLS habilitada em todas as seis tabelas; nenhuma política permissiva. Sem privilégios diretos de anon, authenticated ou service_role. Sem endpoint público e sem administrador/escopo real inicializado. Bootstrap administrativo e fachada autenticada serão homologados depois, não usar o SQL de teste para inicializar produção.
- Alterações de permissão auditadas; impede revogação do último administrador vigente. Auditoria de criação de conta e de lançamento. Senha administrativa e aprovação de operações sensíveis ainda não implementadas: nenhuma função de estorno, perdão, desconto ou devolução é exposta.
- Domínio TypeScript isolado para conversão exata de entrada decimal em centavos, contratos de tipos e prévia de transferência. Não modifica nem substitui App, Agenda, Contratos, páginas, APIs ou rotinas de produção.
- O schema candidato fica em `supabase/financeiro/f01/`, propositalmente fora de `supabase/migrations/` para impedir instalação automática. Após homologação e disponibilidade do CLI, gerar e validar migration oficial; não aplicar arquivo candidato direto em produção.

## Execução e evidências
SQL: com acesso de teste a um PostgreSQL Supabase isolado, com ao menos um usuário interno vigente no Auth e sem schema financeiro_interno pré-existente:
```sh
# Somente homologação/isolado. A conexão deve ser verificada antes.
{ printf 'BEGIN;\n'; cat supabase/financeiro/f01/001_fundacao.sql supabase/financeiro/f01/002_testes.sql; printf '\nROLLBACK;\n'; } | psql -X -v ON_ERROR_STOP=1
```
A suíte usa dados sintéticos e claims simulados dentro de uma transação privilegiada de teste; NÃO autentica o operador real nem testa a futura fachada HTTP. A conexão é encerrada com rollback inclusive diante de erro. Em HML PostgreSQL 17.11, houve falha inicial por alias ambíguo da suíte, corrigida em 2ae9ba1; nova execução retornou PASS, 22 cenários e rollback confirmado. Sem persistência de schema ou fixtures. Testes incluem ACL/RLS, negação sem JWT, isolamento, concessão/revogação, último administrador, conta duplicada, saldo inicial, idempotência/conflito, conservação de saldos, entrada inválida, data futura, conta alheia, origem não implementada, mutação/exclusão, partida desbalanceada, atomicidade e auditoria.
```sh
node --experimental-strip-types frontend/src/financeiro/dominio/testesFundacao.ts
```
27 verificações passaram no Node 22.16.0, arquivos executados com hashes Git idênticos aos versionados. Não equivale à build integral do frontend.

## Roadmap e limites
F02: integração exclusivamente prospectiva (decisão do proprietário em 03/12/2026). Ignorar todos os pagamentos existentes antes da ativação do novo Financeiro, sem apagar registros comerciais, sem importar dinheiro histórico, sem compor saldo inicial a partir de pagamentos legados. Capturar apenas novos INSERTs de recebimentos de atendimento e pagamentos integrais de ciclo após corte explícito; metadados pendentes ou datas efetivas anteriores à abertura ficam em revisão. F03 integrará as baixas e o livro a partir dessas fontes, não duplicando as entradas.
F03: obrigações e baixas N:N, saldo por tutor, pagamentos parciais, combinados e excedentes, carteira monetária; distinguir principal de juros, multa, descontos, perdão e créditos de serviço.
F04: integração de Agenda e Contratos, travas para renovação e nova venda; manter regras de pagamento integral e não alterar operações comerciais antes dos testes.
F05: despesas, fornecedores, categorias, parcelas, recorrências, pagamentos parciais.
F06: contas financeiras, liquidação e conciliação, taxas, saldo inicial, transferências, aportes/retiradas e fluxo de caixa; reconhecer disponibilidade gerencial imediata.
F07: estornos compensatórios, devoluções, descontos, perdão, fechamento/reabertura auditados com autorização administrativa.
F08: página Financeiro, relatórios, DRE gerencial por competência (receitas dos pacotes reconhecidas conforme realização de serviços, não duplicar recebimento), caixa, projeções e exportação.
F09: recibos privados, cálculo de juros/multa, régua de cobranças; sem envio ou ativação automática antes de aprovação.
F10: testes completos, concorrência real, permissões via API, integração com recebimentos existentes, backup/restauração e conciliação de dados, homologação e autorização de produção.
Pendências comerciais: percentuais e método final de juros/multas, régua de cobrança (proposta 1, 3, 7, 15 dias ainda não aprovada); confirmar saldo negativo em transferências na F06. A F01 não implementa pagamentos de clientes nem as 35 regras completas. O ambiente HML não ficou com a fundação instalada. Não há deploy de produção, migration aplicada em produção ou alteração em arquivos comerciais existentes.
