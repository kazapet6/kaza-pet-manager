# WhatsApp — mensagens transacionais de pacote (implementação controlada)

Status: especificação técnica inicial; **não ativar em produção sem testes de ponta a ponta**.

## Diagnóstico confirmado em 2026-12-04
- Catálogo contém PACOTE_CONTRATADO, PACOTE_ATIVADO, RESUMO_USO_PACOTE, ULTIMO_BANHO_PACOTE, PACOTE_RENOVADO, todos status reservado/conectavel=false.
- PACOTE_ATIVADO: regra e modelo inativos; nenhum template Meta associado.
- Nenhum evento de pacote foi registrado em 2026-12-03; outros eventos de agendamento foram entregues.
- Banco de produção: fdnjhnzigveoypdkdwkq. Preservar fluxos e dados reais.

## Contrato dos eventos
1. PACOTE_CONTRATADO: contrato criado com sucesso (não duplicar com ativação).
2. PACOTE_ATIVADO: pacote passa a ativo após pré-condições comerciais.
3. RESUMO_USO_PACOTE: crédito efetivamente consumido, não no simples agendamento. Incluir consumidos/restantes e próximo banho quando disponível.
4. ULTIMO_BANHO_PACOTE: último crédito efetivamente consumido; evitar dupla notificação com RESUMO_USO_PACOTE (preferir mensagem única combinada).
5. PACOTE_RENOVADO: nova vigência criada; se pagamento pendente, não declarar pacote liberado.

## Garantias obrigatórias
- Gerar evento na mesma transação da mutação de pacote ou por outbox durável com reconciliação.
- Chave idempotente (empresa, pacote, ciclo, operação, tipo), UNIQUE e inserção ON CONFLICT DO NOTHING.
- Ler nome do tutor apenas pelo primeiro nome na mensagem; nome completo preservado internamente.
- Resolver saldo do ciclo vigente no instante da emissão, sem duplicar créditos ou notificar cancelamentos/pulos como consumo.
- Verificar telefone, consentimento, opt-out, template aprovado e canal de envio permitido.
- Direct Send somente se a permissão da conta e a categoria do conteúdo permitirem; não presumir dispensa das políticas da Meta.
- Worker deve reservar, enviar, persistir WAMID, reconciliar entrega/leitura e impedir reenvio incerto.
- Não enviar retroativamente a todos os clientes; backfill só de eventos legítimos não notificados e após revisão.
- Não tocar em cobranças (continuam desativadas), Financeiro V1.0 ou agenda de produção.

## Testes para liberação
- Compra, ativação, consumo parcial, último consumo, renovação, pendência de pagamento.
- Repetição de evento, concorrência, falha do worker, timeout após aceite Meta, webhook duplicado.
- Pulo, remarcação, cancelamento, consumo revertido, ausência de consentimento, template rejeitado.
- Um piloto com destinatário autorizado, conferir evento→outbox→WAMID→delivered/read.
- Liberação gradual e monitoramento com chave de desligamento.

## Pendências
Implementar migração, produtores de evento, worker, templates e testes na branch; validar Direct Send e somente então ativar regras.