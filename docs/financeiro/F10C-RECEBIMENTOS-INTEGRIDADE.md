# Financeiro V1.0 — F10C: quitação agrupada e integridade comercial
**NÃO LIBERAR PARA PRODUÇÃO.** Continuação da candidata F10B. Nenhuma migração, implantação, cron, envio WhatsApp, importação de pagamento legado ou ativação financeira persistente.

## F08C — contas a receber
- Consulta paginada por tutor, detalhe de obrigações por pet, valores em centavos e crédito livre; acesso restrito por permissões.
- Recebimento agrupado de avulsos concluídos: seleção explícita ou ordem FIFO; formas PIX, dinheiro e outro; baixa parcial/integral e crédito livre excedente. O grupo usa chave idempotente única e recibos filhos comerciais reais. Todos os registros são atômicos; falha de uma baixa reverte o grupo. A conta financeira, a origem e o tutor são validados no servidor. Ordem de locks: linhas de atendimentos antes do escopo financeiro; concorrência real ainda não testada.
- Cartões agrupados, ciclos, adicionais de pacote, carteira existente e pagamentos combinados ainda não habilitados no agrupador. Não simular forma, não multiplicar taxas de uma transação de cartão. Pagamento individual com cartão e adiantamento já suportados por adaptadores privados anteriores.
- Comprovante consolidado autenticado, com referência, valores, parcelas baixadas, excedente e sinal de estorno. Nome do tutor/pet obtido do cadastro atual, não snapshot histórico; impressão/PDF privado e recuperação de recibos anteriores ainda pendentes. Tela permite consultar e copiar texto após confirmação; não envia mensagens.
- Aba React de contas a receber na flag HML exclusiva: pesquisa, paginação, seleção, valor, forma, data, confirmação, recuperação idempotente de tentativa na sessão. Build e teste browser pendentes. A recuperação da tentativa é limitada à mesma aba/sessão; validar logout, navegação e reconciliação de resposta incerta em homologação. O modo FIFO considera dívidas existentes na data efetiva; a tela ainda precisa explicitar essa diferença na prévia retroativa. Catálogos/contas exigem bootstrap seguro.
- Teste adicional simulou inconsistência comercial na segunda obrigação e comprovou rollback da primeira. O erro inicial de alias do recibo foi corrigido.

## F04E — proteção de integridade
- Gate diferido inativo por padrão; instalação não ativa corte nem integridade. Sem API para ativar.
- Quando ativado, captura comercial nova exige vínculo financeiro com valores, forma, cliente e data correspondentes. Conclusão de avulso/adicional exige obrigação, exceto isenção, zero ou quitação histórica integral. Cancelar atendimento com adiantamento não aplicado ou reverter conclusão com obrigação exige compensação integrada.
- Novo ciclo exige obrigação correspondente quando o gate estiver ativo. A função e trigger foram criadas/testadas sintaticamente no DDL; o caminho de criação/renovação de ciclo com gate ativo ainda não foi testado ponta a ponta. A F04E não altera os endpoints antigos nem garante que todas as operações comerciais estejam integradas; antes de ativar, implementar as rotas de venda/renovação, cancelamento e ajustes, testar todos os caminhos e impedir bypass em UPDATE/DELETE e por outras fontes. Nenhuma ativação operacional ocorreu.

## Evidência
- Referência SQL integrada testada: 2a61152fecf4a5fd76df1832a9b469b759c75c59.
- F08C 16/16, F04E 8/8 — executados novamente com DDL completo F01–F10C, em transações independentes revertidas no HML. Claims simuladas, papel authenticated real na consulta F08C. Não equivalem a HTTP/browser ou teste simultâneo de duas conexões.
- 183 cenários aprovados na regressão F10B; 24 novos aprovados nesta rodada; total acumulado 207 cenários. Não se afirma regressão integral de 207 executada sobre o último commit. O executor psql inclui 16 suítes, 207 cenários; execução psql não realizada nesta sessão.
- Consultas de verificação em produção e HML confirmaram ausência do schema financeiro_interno, API F08C e triggers F04E após rollback. Nenhuma alteração persistente nos bancos.
- Consulta GitHub Actions push sem runs retornados; build integral e testes frontend não confirmados. Não há deploy.

## Pendências obrigatórias
1. Roteamento autenticado de Agenda/contratos para o motor, geração de obrigação na venda e renovação, reconhecimento do consumo e retomada automática. Completar gate com proteção de todas as mutações.
2. Quitação agrupada de cartão, múltiplas formas, carteira existente e ciclos; tratar pagamentos novos de ciclos antigos e mistos legados sem importar recebimento histórico.
3. Cancelamento e devolução, estorno complexo, perdão/desconto de pacote, ajustes de competência, recorrências, fechamento, caixa e configurações.
4. Finalizar comprovante PDF, consulta histórica, compartilhamento autorizado, cobrança, juros/multas. Nenhum envio habilitado.
5. Build, UI, testes HTTP autenticados, duas conexões simultâneas, advisors, backup/restore, migrations oficiais e revisão de drift. Aprovação antes da implantação.
