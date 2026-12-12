# Cobrança automática — Etapa 2: modelos da Meta e roteiro de testes

Tudo nasce **DESLIGADO**. Nenhum modelo foi enviado à Meta e nenhuma mensagem sai enquanto o dono não ligar cada regra.

## 1) Os 3 modelos (categoria Utilidade, idioma pt_BR)

Regras de privacidade (decisão do dono): **sem nome do pet, sem detalhe de serviço, sem frase pedindo para o cliente responder uma palavra para sair (a saída é pelos botões)**.
Variáveis: nome do cliente, valor, quantidade de pendências e vencimento mais antigo.

### cobranca_divida_diaria  (uma mensagem por cliente por dia, somando as dívidas vencidas)
Corpo (nomes das variáveis, na ordem):
```
Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Identificamos {{QTD_PENDENCIAS}} pendência(s) em aberto, no total de {{VALOR_TOTAL}}, a mais antiga com vencimento em {{DATA_VENCIMENTO_MAIS_ANTIGO}}. Se você já pagou, desconsidere esta mensagem. Se tiver qualquer dúvida, use um dos botões abaixo.
```
Botões de resposta rápida (exatamente 2, nesta ordem): **Desconheço esta cobrança** · **Falar com a equipe**

### cobranca_pacote_lembrete  (2 dias antes da data do ciclo)
```
Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. Lembrete: o pagamento do seu pacote, no valor de {{VALOR_PACOTE}}, vence em {{DATA_VENCIMENTO}}. Se você já pagou, desconsidere esta mensagem. Dúvidas? Use o botão abaixo para falar com a nossa equipe.
```
Botão de resposta rápida (só 1): **Falar com a equipe**

### cobranca_pacote_vencimento  (no dia da data do ciclo)
```
Olá, {{NOME_CLIENTE}}! Aqui é da Kaza Pet. O pagamento do seu pacote, no valor de {{VALOR_PACOTE}}, vence hoje ({{DATA_VENCIMENTO}}). Se você já pagou, desconsidere esta mensagem. Dúvidas? Use o botão abaixo para falar com a nossa equipe.
```
Botão de resposta rápida (só 1): **Falar com a equipe**

Observações para criar no painel da Meta: categoria **Utilidade**; no painel as variáveis viram {{1}}, {{2}}… na mesma ordem acima; os botões são do tipo **Resposta rápida** (não "Chamada" nem "URL"). Exemplos de preenchimento: nome "Maria", valor "R$ 176,00", quantidade "2", data "26/12/2026".

### cobranca_resposta_recebida  (resposta automática quando o cliente clica em um dos botões)

Categoria: **Utilidade** · Idioma: **pt_BR** · **SEM botões** · NÃO foi enviado à Meta (o dono decide quando).
```
Olá, {{NOME_CLIENTE}}! Recebemos sua resposta sobre a cobrança. Nossa equipe vai entrar em contato com você.
```
Usa só o nome do cliente (no painel da Meta vira {{1}}). Vale 1 vez por clique; a regra nasce DESLIGADA.

## 2) O que ainda falta para poder LIGAR (não foi feito nesta etapa)
1. **Vincular o modelo aprovado à regra.** O editor da Mensageria hoje só vincula modelos que ele mesmo criou e que não têm botões. Falta ensinar o editor (ou criar uma tela própria) a vincular um modelo com botões. Sem isso a regra não consegue ser ligada.
2. **Resposta automática de confirmação** ("Recebemos sua resposta. Nossa equipe vai entrar em contato.") dentro das 24 h: o clique já é registrado (aviso + pausa), e o aviso fica marcado como "resposta pendente", mas o envio dessa frase pelo robô de mensagens ainda não foi ligado.
3. O **robô que consome a fila** (Edge `mensageria-consumir-eventos`) já sabe enviar botões de resposta rápida, mas não está publicado no HML.

## 3) Roteiro de testes manuais no HML (adaptado da seção 12 do desenho)
Pré-requisito: usar só clientes de teste do HML. Nunca ligar regra no HML sem combinar.
1. **Regras desligadas:** abrir Financeiro → "Prévia da cobrança de hoje" mostra "Cobrança automática: desligada". Conferir que a tabela de fila não ganha linhas de cobrança.
2. **Prévia:** com uma dívida vencida de teste, a prévia lista o cliente com valor e quantidade; domingo e feriado mostram o aviso "não se cobra".
3. **Pagamento antes do envio:** pagar a dívida na Agenda; a prévia deve deixar de listar o cliente.
4. **Perdão:** em "Quem está devendo" clicar em "Perdoar dívida"; sem motivo ou com senha errada o botão não conclui; com motivo e senha certa a dívida some do total e o ciclo aparece como "Perdoado" em Contratos.
5. **Pausa por clique** (simulada pelo teste automático, porque exige mensagem real): após o clique, o aviso aparece em "Avisos dos clientes" e a dívida continua em "Quem está devendo" com a etiqueta "Cobrança pausada". "Retomar cobrança" tira a pausa e resolve o aviso.
6. **Contrato pausado ou cancelado:** a dívida sai da lista e não entra na prévia.
7. **Domingo e feriado:** a prévia mostra bloqueio; a rotina diária não cria nada.
8. **Uma mensagem por cliente por dia:** cliente com 2 dívidas aparece 1 vez na prévia, com valor somado.
