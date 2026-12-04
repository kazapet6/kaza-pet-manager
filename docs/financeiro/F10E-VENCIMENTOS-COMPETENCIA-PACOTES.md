# Financeiro V1.0 — F10E: vencimentos, competência e prévia proporcional
**NÃO LIBERAR PARA PRODUÇÃO.** Continuação da F10D. Sem deploy, migração persistente, importação de recebimentos históricos ou envio WhatsApp.

## Vencimento de avulsos
- F03 valida D+1 em America/Sao_Paulo; F04 gera a obrigação em D+1; F04E exige o mesmo vencimento na verificação diferida.
- D = dia da conclusão, D+1 = vencimento ainda pendente, D+2 = primeiro dia de atraso. Não altera a data de competência nem impede pagamento antes do vencimento.
- Fixtures F03, F06, F07, F08, F09, F04C, F04D, F04G e F07B adequadas. F09 testou especificamente uma dívida vencendo hoje que não integra a régua, enquanto a antiga vencida entra no intervalo de 3 dias. Primeira tentativa falhou por a fixture não corresponder ao intervalo configurado; corrigida e retestada.
- Regressão de 66 cenários F03/F06/F07/F08/F09 passou no HML com DDL base F01–F09 no commit f89cda1defe6bf0c42220d6d52d93f69b2373734. As outras fixtures ajustadas ainda exigem rerun completo.

## F04H — competência dos pacotes
- Rateio proporcional ao preço unitário calculado do snapshot dos itens; valor total é o contratado, incluindo ajuste comercial, com divisão e resto exatos em numeric e desempate estável por item/ordinal. Imutável por ciclo. Peso total zero, quantidades inválidas e rateios sem correspondência ficam bloqueados.
- Criação automática do rateio no INSERT de ciclo depois da obrigação F04F, apenas com integridade ativada. Fixture de contrato com itens comprovou criação e soma exata sem reconhecer receita nem caixa.
- Consumo real de crédito pelo evento atendimento_concluido: debita receita diferida e credita receita de serviços, sem caixa novo. Exige ciclo prospectivo pago, saldo zero, ator autorizado, estado consumido e rateio existente. Uma linha por crédito e evento; bloqueia reversão de consumo via evento até existir compensação integrada. Créditos sem valor monetário recebem evidência sem partidas de zero. Pulos/remarcações não geram receita. Não importar consumos históricos.
- O cálculo proporcional por peso do preço unitário foi uma decisão técnica para pacotes com serviços heterogêneos; confirmar durante homologação. Créditos perdidos e estorno/cancelamento, alterações comerciais posteriores e cobertura contra bypass de atualização direta ainda precisam de tratamento e teste. Worker sem identidade autorizada permanece não integrado.

## F04I — prévia de cancelamento
- RPC de consulta com permissão ajustes.solicitar: ciclo integralmente pago, aberto, com pagamento comercial vinculado, sem ajustes/estorno ou créditos perdidos/indefinidos. Mostra contratado, consumido, saldo proporcional, créditos e detalhamento por serviço. Não faz cancelamento, liberação de carteira, devolução ou aprovação. Revalidar sob lock na execução futura; não aceitar a prévia como prova de aprovação.
- Cenários de prévia antes/depois de consumo real, ciclo inválido e ACL. Execução definitiva ainda não implementada.

## Evidência
- F04F 9/9 e F04H 10/10 juntos em 1099fbec431e6f63235308539095f10a4e2378eb.
- F04H/F04I 13/13 em 577494ca497a1b3b6d62ec20fbc00ed04464d28b, com DDL de dependências F01–F09, F04B/C/D/E/F/G/H/I (sem fachadas não necessárias). Pagamento e conclusão reais em HML com fixture de corte retroativo apenas dentro da transação; não reproduzir em produção. Todas revertidas.
- Total acumulado de cenários distintos: 238 anteriores + 1 F04F + 10 F04H + 3 F04I = 252. Os 66 de regressão são repetidos, não somar. Não se afirma execução integral dos 252 sobre a nova revisão. Executor de 20 suítes atualizado em 8c8b2d70412f7f9b95d4bbe64900b765112b2947.
- Conferência de ambos os projetos confirmou schema, RPC e triggers novos ausentes após rollback. CI anterior comprovada na F10D; sem nova mudança no frontend nesta rodada.

## Prioridades restantes
1. Executar cancelamento proporcional com compensação contábil, decisão crédito/devolução, validação administrativa e atomicidade comercial; tratamento de créditos perdidos e estornos.
2. Roteamento de endpoints Agenda/contratos, identidade do worker, retomada após quitação, cobertura de bypass e concorrência.
3. Configuração de contas/saldos iniciais, permissões, taxas/recorrências, recibos PDF, cobrança, juros/multas.
4. Regressão SQL integral, navegador/login/HTTP e segurança, backup/restore e aprovação antes de qualquer deploy.
