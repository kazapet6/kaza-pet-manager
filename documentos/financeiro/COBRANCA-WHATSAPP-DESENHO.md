# Cobrança automática no WhatsApp — DESENHO (Etapa 2)

Data: 12/12/2026. Branch: `feature/financeiro-etapa1`. **Somente desenho: nenhum código, nenhuma migration e nenhuma regra foram criados.**
Nada aqui vale até o dono aprovar as regras e a gente testar em HML. A regra nasce **desligada**.

## 1. Resumo em linguagem simples
- Reaproveitamos o mesmo "motor" das mensagens que já existem (as regras por evento, a fila de envio e a trava `lote_ativo_desde`, o mesmo usado em "Último banho do pacote" e "Resumo do uso do pacote").
- Três tipos de mensagem: **lembrete 2 dias antes** do vencimento do pacote, **aviso no dia** do vencimento e **cobrança diária** (seg. a sáb., 09:00) para quem está devendo.
- **Antes de cada envio** o sistema confere de novo se a dívida ainda existe. Quem acabou de pagar não recebe.
- **Perdoar dívida** é uma ação separada, com senha de administrador e motivo, que para a cobrança e registra o valor como **prejuízo** (para o futuro DRE).
- Se o cliente responder "parar", a cobrança para e o dono é avisado na tela.

## 2. O que já existe (estudado)

### 2.1 Motor atual das mensagens (`mensageria_interna`)
- `whatsapp_regras_evento` (uma linha por unidade e evento): `lote_ativo_desde` (nulo = desligada), `hora_local`, `janela_inicio/fim`, modelo Meta (`meta_template_id`, `meta_nome`, `meta_corpo`, `tags_parametros`).
- `whatsapp_outbox_eventos`: fila. **Chave única por (empresa, unidade, evento, ocorrência)** — isso já impede duas mensagens iguais. Só entra na fila se a regra estiver ligada e a ocorrência for posterior a `lote_ativo_desde`.
- `whatsapp_outbox_tentativas`: uma linha por tentativa (reserva, número, estado, `wamid`). É o registro de cada tentativa.
- `whatsapp_outbox_transicao(...)`: reserva, despacha, recupera e reconcilia. **É aqui que cada evento é conferido de novo no momento do envio** (hoje há uma conferência por evento, ex.: Último banho).
- Eventos do catálogo hoje: `LEMBRETE_AGENDAMENTO`, `NOVO_AGENDAMENTO`, `PACOTE_ATIVADO`, `PACOTE_RENOVADO`, `PET_PRONTO`, `RESUMO_USO_PACOTE`, `ULTIMO_BANHO_PACOTE` (conferido no HML).
- Consentimento: `whatsapp_consentimentos` e função `whatsapp_registrar_consentimento(..., p_permitido, ...)`.
- Respostas dos clientes: o webhook guarda cada mensagem recebida (`mensageria_webhook_itens_meta`, tipo `mensagem_inbound`) e o corpo completo em `mensageria_webhooks_meta.payload`.

### 2.2 Já existe um desenho antigo de cobrança (não está em uso)
A migration `20261128122840_cobrancas_whatsapp_producao.sql` criou uma cobrança **semanal** em outro caminho (`whatsapp_cobranca_config`, evento `CLIENTE_ENTROU_INADIMPLENCIA`, mensagens em `public.mensageria_mensagens`). Ela já tem: cálculo de saldo, reconferência no envio, variáveis `VALOR_EM_ABERTO` e `DATA_REFERENCIA` e opt-out por `mensageria_preferencias`.
- Em 28/11 o registro de produção dizia **"zero configurações de cobrança ativas"**. **Não conferi o estado de hoje em produção** (regra do projeto: não tocar em produção). O HML não tem essa tabela.
- **Recomendação:** usar o motor novo (2.1) com a regra do dono (diária, seg. a sáb.) e **manter o desenho antigo desligado**, para nunca cobrar duas vezes. Reaproveitar dele só as ideias (cálculo do saldo e variáveis).

### 2.3 Dinheiro devido (Etapa 1)
A consulta `financeiro_resumo` (tela Financeiro) já define "quem deve": ciclo de pacote com `situacao_financeira='pendente'` e contrato ativo; avulso concluído, não isento, com saldo > 0 (em atendimento de pacote só conta o adicional). A cobrança deve usar **a mesma definição** (uma função única de saldo), para a tela e a mensagem nunca discordarem.

## 3. Modelo de Meta (WhatsApp): o que encontrei
- **HML:** zero rascunhos, zero submissões e zero estados (`whatsapp_editor_rascunhos`, `whatsapp_modelos_meta_submissoes`, `whatsapp_modelos_meta_estados`); `mensageria_templates_meta` também vazia. **Não existe modelo de cobrança/pagamento pendente no HML.**
- **No código e nos documentos do repositório:** nenhum modelo de cobrança. Só aparecem o texto base de variáveis (`VALOR_EM_ABERTO`, `DATA_REFERENCIA`) e o modelo do Último banho (`kaza_editor_ceb3745c83fe401a9f7c139ae45deb99`, ID 1463219435791929).
- **Produção:** é onde ficam os modelos reais. **Não consultei** (regra "não tocar em produção"). Se o dono acredita que já existe, falta eu fazer **uma consulta só de leitura** nessas tabelas em produção (peço o "sim" na seção 11) ou o dono conferir no painel da Meta.
- **Se não existir, sugestão de texto** (categoria **Utilidade**, idioma pt_BR). Variáveis: nome do cliente, nome do pet, valor, vencimento.
  1. **Lembrete 2 dias antes (pacote):** "Olá, {{1}}! Lembrete da Kaza Pet: o pacote do {{2}} no valor de {{3}} vence em {{4}}. Se já pagou, desconsidere esta mensagem."
  2. **No dia (pacote):** "Olá, {{1}}! Hoje é o vencimento do pacote do {{2}} ({{3}}). Se já pagou, desconsidere esta mensagem."
  3. **Cobrança diária:** "Olá, {{1}}! Consta em aberto na Kaza Pet o valor de {{3}} referente ao {{2}} (vencimento {{4}}). Se já pagou, desconsidere. Para não receber estes avisos, responda PARAR."
- **Passo do dono no painel da Meta:** Gerenciador do WhatsApp → Modelos de mensagem → Criar modelo → categoria **Utilidade** → colar o texto → enviar para aprovação. (Também dá para criar pelo editor do sistema, na Mensageria, que registra a submissão.) Esperar o estado **APPROVED** antes de qualquer teste. A Meta pode reclassificar texto de cobrança como Marketing; por isso o texto é factual, sem oferta.

## 4. Modelo de dados (proposta)
Tudo novo, em migration candidata, aplicada primeiro só no HML, com rollback.

### 4.1 Eventos e regras (reuso do motor)
- Três eventos novos no catálogo: `COBRANCA_PACOTE_LEMBRETE`, `COBRANCA_PACOTE_VENCIMENTO`, `COBRANCA_DIVIDA_DIARIA`.
- Uma linha em `whatsapp_regras_evento` por evento, **com `lote_ativo_desde` nulo** (desligada). `janela_inicio/fim` define a hora permitida (sugestão 09:00 a 11:00).
- **Ocorrência (anti-duplicidade):** `ocorrencia = 'cobranca:' || obrigacao || ':' || AAAA-MM-DD` onde `obrigacao` = `ciclo:<id>` ou `atendimento:<id>`. A chave única que já existe garante **no máximo 1 cobrança por dívida por dia**. Lembrete e vencimento usam `...:d-2` e `...:d0` (uma vez por ciclo).

### 4.2 Perdão de dívida (tabela própria)
`financeiro_baixas` (só o servidor acessa; RLS ligada; sem acesso direto):
| campo | para quê |
| --- | --- |
| id, `chave_idempotencia` (única) | evitar perdão repetido por duplo clique |
| tipo (`perdao`) | espaço para outros tipos no futuro |
| `obrigacao`, `ciclo_id`, `atendimento_id`, `contrato_id`, `cliente_id`, `pet_id` | qual dívida |
| `valor_perdoado` | saldo no instante do perdão (pagamentos parciais ficam preservados) |
| `motivo` (obrigatório, mínimo de caracteres) | auditoria |
| `perdoado_por`, `perdoado_em`, `autorizacao` | quem, quando e como foi autorizado |
Regras: **uma baixa por obrigação** (índice único); não há "apagar" (só um novo registro de estorno, se um dia for preciso). Vista `financeiro_perdas` (valor, data, motivo) alimenta o futuro **DRE como prejuízo**.

### 4.3 Preferência de cobrança e opt-out
- Reaproveitar `whatsapp_consentimentos`/`mensageria_preferencias`: um registro "não cobrar" por cliente e canal, com origem `resposta_cliente`, data e a mensagem recebida (id do webhook).
- Tabela de avisos ao dono `financeiro_avisos` (tipo `optout_cobranca`, cliente, quando, lido_em) para a tela mostrar "Fulano pediu para parar" até o dono marcar como visto.

### 4.4 Feriados (parametrizável)
`financeiro_feriados(data, nome, ativo)` + chave de configuração "não cobrar em feriados nacionais" (padrão: **desligada** até o dono decidir).

## 5. Quando o sistema avalia (cron diário)
- Uma rotina diária (pg_cron) às **09:00 de São Paulo** (= 12:00 UTC, o Brasil não tem horário de verão), segunda a sábado. O próprio SQL confere o dia da semana em `America/Sao_Paulo` e **recusa domingo**.
- A rotina só **cria os eventos do dia** (idempotente: rodar duas vezes não duplica). Quem envia é o despachante que já existe, dentro da janela da regra.
- Ela olha: (a) ciclos de pacote pendentes cuja data âncora é daqui a 2 dias (lembrete) ou é hoje (vencimento); (b) dívidas vencidas = ciclo pendente com âncora **anterior a hoje** e atendimentos avulsos com saldo.
- Se a rotina falhar, **não envia atrasado** fora da janela (a ocorrência do dia expira na janela). No dia seguinte roda normal.

## 6. Mensagens por etapa
| Etapa | Quando | Quem recebe | Cuidados |
| --- | --- | --- | --- |
| Lembrete | 2 dias antes da data âncora do ciclo | pacote com ciclo pendente | pergunta aberta: se cair no domingo (seção 11) |
| Vencimento | no dia da data âncora | idem | uma vez por ciclo |
| Cobrança diária | todo dia, 09:00, seg. a sáb. | pacote vencido ou avulso com saldo | sem limite de mensagens (regra do dono), até pagar, perdoar ou pedir para parar |

## 7. Conferência no momento do envio (nunca cobrar quem acabou de pagar)
No passo de **reserva** do envio (dentro de `whatsapp_outbox_transicao`, onde hoje cada evento é reconferido) o sistema recalcula, na hora, **na mesma transação e com trava no ciclo/atendimento** (como a cobrança antiga já fazia):
1. o saldo > 0 pela **mesma função** da tela Financeiro;
2. não existe perdão para a obrigação;
3. o cliente tem consentimento e não pediu para parar;
4. hoje não é domingo (nem feriado, se a chave estiver ligada) e está dentro da janela;
5. a ocorrência é a de hoje.
Se qualquer item falhar, a ocorrência é **invalidada** (`invalidado_em`) e nada é enviado. O valor e o vencimento da mensagem vêm dessa conferência, não da hora em que a fila foi montada.
**Mudança necessária e arriscada:** `whatsapp_outbox_transicao` hoje tem trechos por evento; a migration vai acrescentar os três novos eventos. Como é uma função crítica, a migration terá a mesma trava das anteriores ("só roda se a função estiver como na versão conhecida") e rollback.

## 8. Perdoar dívida
- **Quem:** só administrador com `creditos_admin` e que **digita a senha de novo** (mesmo padrão do "Pular banho" em `alterar-status-atendimento`: a função de servidor reautentica a senha e só então grava; a senha nunca é salva nem aparece em log).
- **Pedido:** motivo obrigatório + confirmação mostrando cliente, pet e valor.
- **O que acontece, na mesma transação:** cria a linha em `financeiro_baixas`; o saldo da obrigação passa a ser **0** nas contas de "quem deve"; cobranças pendentes da fila dessa obrigação são invalidadas; registra auditoria (quem, quando, valor, motivo).
- **Ciclo de pacote perdoado (não usar `isento`):** `isento` significa "não é para cobrar por política" e não gera prejuízo. Proposta: acrescentar o valor **`perdoado`** à lista permitida de `contrato_ciclos.situacao_financeira` (hoje: pendente, parcial, pago, isento) e acrescentar um campo/registro que aponte para a baixa. Todos os lugares que hoje leem a situação precisam tratar `perdoado` como "quitado, sem dinheiro" (tela Financeiro, conclusão do atendimento, Agenda, mensageria de saldo, mensagens do pacote).
- **Créditos e ciclo:** o perdão **não cancela** créditos nem o ciclo (as regras de negócio já dizem que inadimplência não cancela contrato nem reserva). O cliente continua usando os banhos do ciclo. **Pergunta ao dono:** se o contrato tem renovação automática, o próximo ciclo nasce pendente de novo (e volta a ser cobrado)?
- **Mensagens do pacote:** Resumo e Último banho continuam normais. Só as de cobrança param.
- **Avulso:** perdoa só o saldo restante; pagamentos já feitos continuam como entrada.
- **Prejuízo:** entra em `financeiro_perdas` com a data do perdão. Isso é o insumo da **Etapa 3 (DRE: despesas e lucro)**, que precisará dessas perdas.

## 9. "Parar" (opt-out)
- **Como detectar:** o webhook já guarda toda mensagem recebida. Um processo novo lê as mensagens recebidas ainda não tratadas, ignora acentos, maiúsculas e pontuação e reconhece uma lista curta (`parar`, `pare`, `sair`, `stop`, `cancelar`, `descadastrar`, `não quero receber`...). Liga o telefone ao cliente pelo mesmo caminho que o roteamento de respostas e os cliques já usam.
- **Efeito:** grava a preferência "não cobrar" (4.3), invalida cobranças pendentes dele e cria o aviso na tela do dono ("Fulano pediu para parar de receber cobrança — a dívida continua em aberto").
- **Importante:** a dívida **continua** em "Quem está devendo"; só a mensagem automática para. O dono cobra por outro meio.
- **Pergunta:** "parar" bloqueia só a cobrança (proposta) ou **todas** as mensagens automáticas? Também precisa um jeito de **reativar** (cliente escreve "voltar", ou o dono reativa na tela).
- **Cuidado:** palavra solta ("sair") pode aparecer numa conversa normal. A lista deve ser conservadora e o aviso ao dono sempre mostra o texto recebido.

## 10. Riscos
1. **Primeira ativação manda tudo de uma vez:** todo mundo que já deve receberia mensagem no mesmo dia. Mitigação: modo "só simular" (lista na tela do que **seria** enviado, sem enviar) e liberar aos poucos, com teto por dia só na ativação.
2. **Sem limite de mensagens por dia/semana:** risco de reclamação, denúncia no WhatsApp e queda da qualidade do número da Meta (pode reduzir limite de envio ou bloquear). A regra do dono é sem limite; deixo um parâmetro de teto **desligado**, para ligar se for preciso.
3. **Dois sistemas de cobrança (2.2):** se o antigo for ligado, o cliente recebe dois avisos. Manter o antigo desligado e testar isso.
4. **Mudar `whatsapp_outbox_transicao`:** função crítica; errar aqui afeta todas as mensagens. Guarda de versão + rollback + teste no HML primeiro.
5. **Saldo diferente entre tela e mensagem:** resolvido usando uma função única.
6. **Pagamento no mesmo minuto do envio:** a conferência com trava na hora da reserva reduz a janela a quase zero, mas não a elimina para uma mensagem que já saiu da fila para a Meta.
7. **Telefone errado ou compartilhado:** cobrança para a pessoa errada (exposição de dívida). Só cobrar número com consentimento registrado; conteúdo mínimo (valor, sem detalhes de serviço).
8. **Modelo recusado ou reclassificado pela Meta** (cobrança como Marketing). Ter texto neutro e plano B.
9. **Domingo/feriado:** coberto por regra; fuso sempre `America/Sao_Paulo`.
10. **Perdão indevido:** exige senha, motivo e fica auditado; sem opção de apagar.

## 11. Perguntas em aberto para o dono
1. **Feriados nacionais:** cobrar ou não? (a tabela de feriados fica pronta e a chave desligada).
2. **Lembrete no domingo:** se 2 dias antes cair num domingo, enviar no sábado, na segunda ou mesmo assim? (A regra "nunca aos domingos" foi dita para cobrança; vale também para lembretes?)
3. **Avulso:** quando passa a ser inadimplente — no próprio dia da conclusão ou no dia seguinte? (sugestão: dia seguinte).
4. **Mais de uma dívida do mesmo cliente:** uma mensagem por dívida por dia (regra atual) ou uma mensagem só por cliente somando tudo? (sugestão: uma só por cliente.)
5. **"Parar"** bloqueia só a cobrança ou todas as mensagens? E como reativar?
6. **Renovação automática** de contrato com ciclo perdoado: o próximo ciclo nasce pendente?
7. **Janela de envio:** só às 09:00 ou aceitar até quando (sugestão 09:00 a 11:00)?
8. **Desenho antigo de cobrança semanal:** posso confirmar em produção (só leitura) que está desligado, e a consulta (só leitura) dos modelos da Meta em produção?
9. **Quem pode perdoar:** só quem tem `creditos_admin` (hoje só o dono?) ou também outros administradores?
10. Limite de teto ao ligar pela primeira vez (ex.: 20 cobranças no primeiro dia)?

## 12. Plano de testes em HML (com o "sim" do dono)
Pré-requisitos: modelo **APPROVED**; cliente e telefone **de teste** com consentimento; regra com `lote_ativo_desde` nulo.
1. Aplicar a migration candidata só no HML. Conferir que **nada** foi enfileirado (regra desligada).
2. Ligar a regra só para a unidade de teste e só para um cliente de teste.
3. **Lembrete:** ciclo pendente com âncora daqui a 2 dias → 1 mensagem. Rodar a rotina de novo → continua 1.
4. **Vencimento:** âncora hoje → 1 mensagem.
5. **Diária:** ciclo vencido → mensagem às 09:00 de seg. a sáb.; simular domingo → nada; simular feriado com a chave ligada → nada.
6. **Pagou antes de enviar:** registrar o pagamento entre a criação da fila e o envio → mensagem **não** sai (ocorrência invalidada).
7. **Avulso com saldo** → cobra; pagamento parcial → continua cobrando o saldo; pagamento total → para.
8. **Perdão:** sem senha → recusa; senha errada → recusa; com senha e motivo → cobrança para, baixa registrada, prejuízo aparece na vista de perdas; perdoar de novo (duplo clique) → não duplica.
9. **Opt-out:** responder "PARAR" → preferência gravada, cobrança para, aviso aparece na tela; responder "voltar" (se aprovado) → volta.
10. **Dois dias seguidos:** no máximo 1 mensagem por dívida por dia; cada tentativa aparece em `whatsapp_outbox_tentativas`.
11. **Isento / contrato pausado ou cancelado / atendimento cancelado:** nenhuma cobrança.
12. Conferir que o desenho antigo (cobrança semanal) continua desligado e que nada de produção foi tocado.
13. Ao final, desligar a regra (`lote_ativo_desde` = nulo) e anotar o resultado em `documentos/financeiro/`.

## 13. Próximas etapas (fora deste documento)
- **Etapa 3 — DRE (despesas e lucro):** precisará das **perdas** registradas no perdão (`financeiro_perdas`) como linha de prejuízo, além das entradas da Etapa 1.
- Aprovação das respostas da seção 11 → só então escrever a migration candidata, a função de servidor do perdão e o processo de "parar".
