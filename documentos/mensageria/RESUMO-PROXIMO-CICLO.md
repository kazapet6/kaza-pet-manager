# Resumo de uso do pacote: data do próximo ciclo

Branch: `feature/resumo-proximo-ciclo` (saiu da `producao`, commit `f00736a`).
Estado: **rascunho. Nada aplicado em nenhum banco de produção, nada publicado.**

## O problema
Quando o pacote não tinha próximo atendimento agendado, o Resumo mandava "A definir" em *Próximo atendimento*.

## A regra (decidida pelo dono: opção A)
A mensagem (modelo `kaza_editor_310212c1a80b4b578eeed3af8cf65cb5`, versão 1) **não muda**. Ela só usa a variável da data (`{{7}}` = `DATA_PROXIMO_BANHO`); não usa horário, então horário vazio não deixa buraco na frase.

Ordem do que vai na data:
1. **Há próximo atendimento agendado ou confirmado no ciclo**: continua a data dele. Nada muda.
2. **Não há agendado e o ciclo atual foi TODO usado** (nenhum crédito pendente; crédito perdido não conta como pendente): **data prevista de início do próximo ciclo** (dd/mm/aaaa).
3. **Não há agendado, mas ainda sobra crédito pendente no ciclo**: texto de antes ("A definir"). **Nunca** mostra a data do próximo ciclo nesse caso.
4. **Contrato sem renovação automática, inativo, ciclo não pago, ou sem dados para calcular**: texto de antes ("A definir"; ou "Não há outro banho neste ciclo" quando o ciclo está todo usado).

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
- Regra A: a previsão do próximo ciclo só aparece com o ciclo todo usado. Assim a cliente nunca lê a data do próximo ciclo achando que é o banho que ainda sobra.
- Mesma data que a renovação automática, para não existirem duas contas diferentes.
- Em erro de cálculo a função devolve vazio e a mensagem cai no texto de antes. Ela nunca impede o resumo de sair.

## Riscos
- A data é uma previsão. A renovação pode mudar se a Agenda não tiver vaga.
- Ciclo seguinte que pede revisão/sem vaga: cai em "A definir".
- Resumos já criados e aguardando envio não são alterados (a data é gravada no momento do evento).
- Com a regra A, quem tem crédito sobrando e nada agendado continua vendo "A definir" (é o comportamento de antes, de propósito).

## O que foi testado
- Testes locais (`test:resumo-proximo-ciclo`): com próximo agendado; sem próximo e com renovação; sem próximo e sem renovação; ciclo 2 em diante; cadência semanal; atraso; contrato inativo e ciclo não pago; **sobra crédito pendente sem agendamento (não mostra)**; **ciclo todo usado sem agendamento (mostra)**; **ciclo todo usado com próximo agendado (mostra o agendado)**; texto final do modelo sem buraco.
- Leitura em produção (só SELECT), o que a função nova devolveria hoje (09/12/2026):

| Contrato | Situação | Devolveria |
|---|---|---|
| `f8e9686b…` ciclo 1 | todo usado; ciclo 2 já existe (reservado) | **06/01/2027** |
| `f8e9686b…` ciclo 2 | ciclo não pago, 3 créditos pendentes | vazio (texto de antes) |
| `96dcaea1…` ciclo 1 | 2 créditos pendentes (banho cancelado a remarcar e hidratação) | **vazio (texto de antes: "A definir")** |

- Ensaio da 1ª versão no ambiente de testes (HML), em transação desfeita: a função compilou e calculou. A mudança da regra A (duas linhas de checagem de créditos) foi testada só localmente e em leitura na produção; **ainda precisa passar pelo HML** antes de qualquer produção.

## Passo de teste (depois do "sim" do dono)
1. Aplicar o SQL no HML. Conferir que a função de captura contém `whatsapp_data_proximo_ciclo`.
2. No HML, com número de teste e a regra do Resumo ligada, pacote quinzenal com renovação automática:
   a. concluir o 1º banho sem agendar o 2º (sobra crédito): deve sair "A definir";
   b. concluir todos os créditos do ciclo sem próximo agendado: deve sair a data prevista do próximo ciclo.
3. Repetir com um pacote sem renovação automática: deve sair o texto de antes.
4. Só depois, com novo "sim", aplicar em produção. Desfazer: `resumo_proximo_ciclo_20261209_rollback.sql`.
