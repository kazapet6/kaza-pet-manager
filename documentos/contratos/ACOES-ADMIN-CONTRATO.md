# Ações administrativas de contrato (Pausar, Retomar, Cancelar, Excluir)

Branch: `feature/contratos-acoes-admin`. **Nada foi aplicado em produção.** Migration só em rascunho:
`supabase/candidatas/contratos_acoes_admin_20261209.sql` (+ `_rollback.sql`).

## Onde fica
Tela Contratos → abrir contrato → "Detalhes do contrato" → seção **Ações administrativas** (só aparece para administrador). Quatro botões; cada um abre uma confirmação em português com **Confirmar** e **Voltar**.

## Regras
- **Pausar**: contrato fica `pausado`; sem renovação de ciclo, sem mensagens de pacote (ativação/renovação pendentes são invalidadas), sem agendamentos novos. Agendamentos futuros: escolha **Manter** (padrão) ou **Cancelar**. Créditos ficam guardados. Motivo opcional.
- **Retomar**: volta a `ativo`. Nenhum ciclo retroativo. Data do próximo ciclo informada (opcional; precisa ser de hoje em diante e cair no dia da semana do contrato); sem data, vale a próxima data prevista. Motivo opcional.
- **Cancelar**: contrato `cancelado`, renovação automática desligada; agendamentos não concluídos cancelados; créditos pendentes viram `perdido`; ciclo atual `cancelado`; eventos de WhatsApp pendentes do contrato invalidados; pergunta "Avisar o cliente por WhatsApp…?" (padrão **Não**: se Sim, o aviso de cancelamento de agendamento segue o fluxo normal). Histórico, pagamentos e atendimentos concluídos ficam intactos. Motivo **obrigatório**. Bloqueia se houver atendimento em andamento.
- **Excluir**: só se não houver atendimento concluído, crédito consumido/perdido/em decisão, pagamento confirmado, financeiro lançado, crédito reaproveitado, mensagem já enviada nem mais de um ciclo. Caso contrário: "Este contrato já tem histórico. Use Cancelar." Se liberado: exige motivo e digitar o nome do pet; apaga contrato e dependentes (ciclos, créditos, ocorrências, agendamentos do ciclo, grupos, eventos pendentes) sem deixar resto.
- Tudo numa transação, idempotente (chave por clique: repetir devolve o mesmo resultado, 1 só auditoria), só administrador (token interno + `whatsapp_admin`, conferido na função de servidor; o banco só aceita chamada do serviço).
- Auditoria: tabela `contrato_acoes_admin_auditoria` (quem, quando, ação, motivo, resumo). Sem chave estrangeira, para sobreviver à exclusão.
- Lista de contratos: selos e filtro de status incluem Pausado e Cancelado.

## Decisões técnicas (tomadas sem perguntar)
- "Administrador" = mesmo critério do WhatsApp/mensageria (`role=internal` e `whatsapp_admin=true`).
- Estados existentes reaproveitados (pausado, cancelado, perdido, ciclo cancelado); nenhum estado novo.
- Retomar só registra a data; o próximo ciclo nasce pela renovação já existente (sem ciclos retroativos).
- Créditos `revisao_legado` não são alterados no cancelamento.
- Excluir desliga, dentro da própria transação, só 5 travas de histórico imutável e religa antes de terminar (testado: 5/5 ativas depois).
- Eventos pendentes de WhatsApp só são invalidados com `set constraints all immediate`, para pegar os criados no mesmo momento.
- Ciclos de TaxiDog não são alterados.
- Texto de modelos Meta e regras de mensagem não foram tocados.

## Testes feitos
- Local: `npm run test:acoes-admin-contrato` (14 testes: regras, só admin, motivo, textos, telas, conteúdo do SQL); `tsc` e `npm run build` ok.
- HML (ensaio numa transação desfeita, nada ficou): prévia dos 4 contratos; pausar manter / repetir mesma chave (1 auditoria) / retomar; pausar cancelando 4 agendamentos; cancelar (6 créditos perdidos, ciclo cancelado, 4 agendamentos cancelados, renovação off); cancelar contrato de 2 ciclos (só o ciclo 2 cancelado); excluir com nome errado (recusa) e certo (zero restos); excluir bloqueado com histórico; cancelar sem motivo (recusa).
- Produção (só SELECT), ver abaixo.

## Produção — o que aconteceria (sem executar)
- **f8e9686b** (2 ciclos; ciclo 2 reservado): **Excluir bloqueado** (atendimentos concluídos, créditos consumidos, ciclo pago, 2 ciclos). **Cancelar**: cancela 2 agendamentos do ciclo 2; 3 créditos reservados voltam e viram perdidos; ciclo 2 cancelado; ciclo 1 fica concluído; renovação desligada; 0 eventos de WhatsApp pendentes. Os 3 consumidos e o pagamento ficam intactos.
- **96dcaea1** (ciclo 1; 2 créditos disponíveis): **Excluir bloqueado** (1 concluído, 1 crédito consumido, ciclo pago). **Cancelar**: 0 agendamentos a cancelar (o único cancelado já estava); 2 créditos disponíveis viram perdidos; ciclo 1 cancelado; renovação desligada; 0 eventos pendentes.

## Riscos
- Cancelar e Excluir são definitivos para o cliente; Excluir apaga sem volta (por isso o bloqueio por histórico).
- Excluir mexe em travas de imutabilidade (dentro da transação; falha desfaz tudo).
- "Retomar" não cria o ciclo sozinho: depende da renovação existente.
- Admin precisa ter `whatsapp_admin` no cadastro de acesso.

## Passo a passo para testar (HML)
1. Com "sim" do dono, aplicar a migration só no HML e publicar a função `contrato-acoes-admin` no HML.
2. Entrar como administrador; abrir um contrato de teste; ver a seção "Ações administrativas".
3. Pausar (manter) → selo "Pausado" → Retomar. Pausar (cancelar) e conferir agenda.
4. Cancelar um contrato de teste com motivo; conferir selo "Cancelado", créditos perdidos.
5. Excluir um contrato novo sem histórico (digitando o nome do pet); tentar excluir um com histórico e ver a mensagem.
6. Entrar como usuário não administrador: a seção não aparece.
7. Produção só depois de novo "sim".

## Registro de aplicação
- 09/12/2026: aplicada em produção em 2 partes (parte 1 pelo Claude: tabela de auditoria e função de prévia; parte 2 pelo Code: função principal `contrato_acao_admin`, migration `contratos_acoes_admin_parte2`).
- Conferido: md5 da função principal `b93dbfa7905db196e5ba866d6a9d5ce0` (17200 caracteres); só `service_role` executa; 5 de 5 travas de imutabilidade ativas; auditoria vazia.
- Função `contrato-acoes-admin` publicada em produção (JWT obrigatório). Teste: OPTIONS 204; POST sem token 401.
- Nenhuma ação (pausar, retomar, cancelar, excluir) foi executada em nenhum contrato.
- Cópia do SQL: `supabase/recovered/production/contratos_acoes_admin_20261209.sql`.
