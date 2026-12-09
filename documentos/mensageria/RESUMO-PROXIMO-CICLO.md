# Resumo de uso do pacote: data do próximo ciclo

Branch: `feature/resumo-proximo-ciclo` (saiu da `producao`, commit `f00736a`).
Estado: **rascunho. Nada aplicado em nenhum banco de produção, nada publicado.**

## O problema
Quando o pacote não tinha próximo atendimento agendado, o Resumo mandava "A definir" em *Próximo atendimento*.

## A regra nova
A mensagem (modelo `kaza_editor_310212c1a80b4b578eeed3af8cf65cb5`, versão 1) **não muda**. Ela só usa a variável da data (`{{7}}` = `DATA_PROXIMO_BANHO`); não usa horário, então horário vazio não deixa buraco na frase.

Ordem do que vai na data:
1. **Há próximo atendimento agendado ou confirmado no ciclo**: continua a data dele. Nada muda.
2. **Não há**, e o contrato é ativo, com **renovação automática**, e o ciclo está pago: **data prevista de início do próximo ciclo** (formato dd/mm/aaaa, como já é feito).
3. **Não dá para calcular com segurança** (sem renovação automática, contrato não ativo, ciclo não pago, sem datas): texto de antes ("A definir"; ou "Não há outro banho neste ciclo" quando o ciclo está todo usado).

## De onde vem a data (nada de regra nova)
É a conta que a renovação automática já usa (`proximaAncora` em `supabase/functions/renovar-contrato/servico.ts`):
- Se o próximo ciclo **já existe** (reservado, em andamento ou concluído): vale a data de início dele.
- Se não existe: última data planejada do ciclo + passos da cadência do banho (7 ou 14 dias, do item "Banho" do contrato; se não houver, o intervalo igual entre as datas do ciclo; senão 7 dias), passando por cima da última data usada e de hoje.
- Ciclo seguinte que pede revisão ou foi cancelado: não promete data.

## Arquivos
- `supabase/candidatas/resumo_proximo_ciclo_20261209.sql` (+ `_rollback.sql`): função nova `whatsapp_data_proximo_ciclo(ciclo)` e a função de captura do resumo com a única mudança na data. Tem trava: não roda se a função atual não for a esperada.
- `supabase/functions/_shared/whatsapp-eventos/proximoCicloResumo.ts` e `testesProximoCicloResumo.ts`; rodar com `npm run test:resumo-proximo-ciclo` (na pasta `frontend`).

## Decisões
- Só a variável da data muda. Modelo da Meta, texto e regras ativas não são tocados.
- Quando restam sessões sem agendamento, a data mostrada é a do próximo ciclo (foi o pedido). Ver o risco abaixo.
- Mesma data que a renovação automática, para não existirem duas contas diferentes.
- Em erro de cálculo a função devolve vazio e a mensagem cai no texto de antes. Ela nunca impede o resumo de sair.

## Riscos
- **Principal:** se ainda restam banhos no ciclo atual sem horário marcado, o cliente vê a data do próximo ciclo e pode entender que é o próximo banho. A frase do modelo é "Próximo atendimento".
- Ciclo seguinte que pede revisão/sem vaga: cai em "A definir".
- A data é uma previsão. A renovação pode mudar se a Agenda não tiver vaga.
- Resumos já criados e aguardando envio não são alterados (a data é gravada no momento do evento).

## O que foi testado
- Testes locais (`test:resumo-proximo-ciclo`): com próximo agendado; sem próximo e com renovação; sem próximo e sem renovação; ciclo 2 em diante; cadência semanal; atraso; contrato não ativo e ciclo não pago; texto final do modelo sem buraco.
- Leitura em produção (só SELECT) com os 2 pacotes de teste de 09/12/2026:

| Contrato | Situação | Data que a função devolveria |
|---|---|---|
| `f8e9686b…` ciclo 1 | ciclo 2 já existe (reservado) | **06/01/2027** |
| `96dcaea1…` ciclo 1 | sem próximo agendado, 1 banho cancelado a remarcar | **06/01/2027** (previsão) |
| `f8e9686b…` ciclo 2 | ciclo ainda não pago | vazio (mantém texto de antes) |

- Ensaio no ambiente de testes (HML), dentro de transação desfeita: a função compila e calcula (7 ciclos lidos, 5 com data). Nada ficou gravado.

## Passo de teste (depois do "sim" do dono)
1. Aplicar o SQL no HML. Conferir que a função de captura contém `whatsapp_data_proximo_ciclo`.
2. No HML, com número de teste e a regra do Resumo ligada: pacote quinzenal com renovação automática, concluir o 1º banho sem agendar o 2º. A mensagem deve trazer a data prevista do próximo ciclo.
3. Repetir com um pacote sem renovação automática: deve sair "A definir".
4. Só depois, com novo "sim", aplicar em produção. Desfazer: `resumo_proximo_ciclo_20261209_rollback.sql`.
