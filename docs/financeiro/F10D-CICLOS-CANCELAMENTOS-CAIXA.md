# Financeiro V1.0 — F10D: obrigação de ciclo, cancelamentos e caixa
**NÃO LIBERAR PARA PRODUÇÃO.** Continuação da F10C, sem implantação, importação de pagamentos históricos, disparos de WhatsApp ou ativação persistente.

## Implementação
- **F04F**: trigger de obrigação de ciclo após INSERT, condicionado à ativação explícita da integridade comercial. Exige ator Auth vigente com permissão financeira, igual ao criador do ciclo. Cria uma obrigação por ciclo e receita diferida; não cria caixa. A data de vencimento usa a maior data entre criação e âncora, seguindo o adaptador anterior. Novos ciclos pendentes inclusive em revisão operacional são tratados como compromisso de venda/renovação; validar política para revisão sem reserva antes da liberação. Nenhuma importação de ciclo anterior. Teste de INSERT real em contrato de fixture (sem invocar fluxo completo de venda/renovação); gate F04E diferido confirmou obrigação. Worker sem sessão Auth/permissão ainda não está integrado; não fabricar JWT nem liberar gate antes disso.
- **F04G**: cancelamento integrado de avulso com adiantamento não consumido. Opção crédito libera reserva para carteira sem entrada adicional; opção devolução contabiliza a saída efetivamente confirmada pelo operador, apenas para recebimentos PIX/dinheiro; não envia PIX nem estorna cartão externamente. Preserva recibo comercial e lançamento original, vincula a resolução com justificativa, impede repetição/reabertura e consumo retroativo do crédito liberado. Núcleo privado com permissão ajustes.aprovar; integrar fachada de cancelamento e aprovação administrativa antes de disponibilizar. Atendimento concluído, pacote, legado misto, devolução em cartão e cancelamento por falta paga ainda requerem tratamento. Painel separa devoluções dos estornos/despesas; recibo informa destino do adiantamento. O extrato mensal bruto × despesas não é fluxo líquido completo.
- **F08D**: API autenticada de contas disponíveis, saldo gerencial, extrato paginado com saldo anterior/final, transferência idempotente por data efetiva. A transferência é registro de movimento já realizado, não ordem bancária. Reusa motor F01 (saldo negativo permitido na candidata, política ainda não definida); operação só permitida após corte e com permissão caixa.transferir. UI de caixa HML com navegação, filtro, transferências e chave preservada na sessão. O backend restringe permissão; UI ainda precisa ocultar ações conforme perfil e validar logout/reconciliação.

## Evidências
| Suíte | Testes | Resultado | Ref SQL |
|---|---:|---|---|
| F04F | 8 | PASS | bf7b281b7e6a416e0d6722ce998c8c5241dde17a |
| F04G | 12 | PASS | 195ce9db7c6b7b1026f8531c1e304bc59959f89d |
| F08D | 11 | PASS | 4150c51fe48cb0f49c2187ffa8eab75bec594e3a |
| Total novo | 31 | PASS | |
F04F usou DDL F01–F10C + F04F. F04G usou DDL necessário incluindo F04F, exceto fachada de agrupamento F08C que não é dependência. F08D usou DDL anterior incluindo F04G, exceto F04F/F08C (independentes). Todos os testes rodaram em transações independentes no HML com rollback confirmado. Total acumulado: 207 anteriores + 31 novos = 238 cenários. NÃO significa regressão integral dos 238 sobre o último commit. Executor atualizado para 19 suítes, não executado via psql nesta rodada (limite de chamadas do conector). Conferência posterior: schema, API caixa e triggers novos ausentes em produção e HML.

## CI — evidência nova
Commit 2dec0f8dc5d4e0b3e984e5662881fd168c16f4d3, GitHub Actions run 47316091788, job 144983431866, concluído com sucesso.
- npm ci, tsc -b && vite build: PASS, sem credenciais reais, sem deploy. Avisos de tamanho de bundle e depreciação das actions Node 20, sem falha.
- Domínio financeiro: 27 (F01) + 18 (F08) = 45 PASS.
- Regressão comercial selecionada: Agenda 73, Novo Agendamento 89, Status 72, conclusão guiada 66, Contratos 50, créditos 74, materialização 33 = 457 PASS.
- Não equivale a UI browser, acesso HTTP com login real, concorrência distribuída ou execução de todas as suítes existentes.

## Pendências obrigatórias
1. Roteamento das Edge/RPC comerciais; identidade de serviço da renovação, retomada automática, criação de ciclo com fluxo completo de venda/renovação, consumo e reconhecimento da receita diferida. Gate não ativado.
2. Corrigir divergência de vencimento encontrada na revisão: F03/F04 hoje usam a data de conclusão para o avulso, enquanto regra aprovada exige o dia seguinte; ajustar validações, relatórios, fixtures e régua de cobrança de forma consistente, antes da liberação.
3. Concluir cancelamentos proporcionais de pacote, devolução/estorno complexo e tratamento de pagamentos anteriores à abertura sem importação; cartão/combinação/carteira em quitação agrupada. Integrar autorização real e fachada de cancelamentos.
4. Configuração de contas e saldo inicial, taxas, recorrências, permissões, fechamento, recibos PDF privados, histórico e compartilhamento autorizado; juros/multas e régua de cobrança ainda não habilitados.
5. Regressão SQL integral, segurança/advisors, testes concorrentes em duas conexões, navegador tablet/desktop e login real, backup/restore, migrations formais, plano de reversão e aprovação antes do deploy.
