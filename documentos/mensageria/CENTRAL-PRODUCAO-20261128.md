# Central de Mensageria em produção

## Base e operação observadas

A resposta HTTPS de `app.kazapetcare.com.br` coincidiu byte a byte com o HTML do contêiner administrado pelo Coolify. A imagem servida tinha o rótulo OCI `78a80a8c1e3880d646e68a8ae65abb5c1fe4b3cc`. Essa revisão estava disponível no bundle local e na VPS.

O cron `kazapet-whatsapp-comercial` estava ativo a cada 10 segundos. O Supabase confirmou uma unidade comercial ativa e zero configurações de cobrança ativas. O worker v1, o webhook v33 e os demais componentes da operação não foram reimplantados.

## Editor

A candidata `1d367404b5616bb22750103c94da4d7edbf45d19` foi construída na Hostinger com `Dockerfile.production` e passou no healthcheck em contêiner sem rede. A build contém o acesso administrativo por unidade, as cinco abas, o catálogo e a prévia, o salvamento no Supabase e a consulta de mensagens e tentativas. O código respeita os recursos informados pela RPC para oferecer histórico de versões e publicação interna.

A publicação interna tem tabela privada, registro por versão e checagem de texto e tags. Ela não escreve em regras de envio nem substitui um modelo da Meta. A revisão automática bloqueou a aplicação de `mensageria_historico_publicacao_interna` em produção por exigir autorização específica.

O túnel administrativo do Coolify em `127.0.0.1:8000` recusou conexão. O console oficial da VPS funcionou para a montagem e a verificação da candidata. A troca de imagem no recurso comercial continua pendente. Guardar o tag anterior `kaza-comercial:78a80a8-preview` para rollback e preservar o domínio e as portas do recurso ao editar apenas sua referência de imagem. Usar `kaza-comercial:1d36740-central` para a etapa de editor e validar as permissões com o administrador existente antes de comunicar a disponibilidade da Central.

## Base das próximas automações

Há uma fila privada sem regras ativas nem dispatcher. O produtor separado de comprovante preserva o código legado `NOVO_AGENDAMENTO`, usado pelo convite em execução. Foram acrescentados produtores de remarcação, cancelamento e consumo real de crédito. Os snapshots usam o estado persistido, só contam créditos do item correspondente e distinguem início e fim de coleta do horário operacional do atendimento. A automação de resumo ainda precisa de associação aos serviços de banho e das tags comerciais restantes.

Ainda faltam o consumidor generalizado, configuração por evento, agenda de lembretes e confirmações separadas, gestão de consentimento na interface, consulta à Meta, eventos de pacote/contrato restantes, eventos de atendimento e financeiro e seus testes integrados. Não há envio novo habilitado. O portal futuro segue fora de execução.

## Verificações

| Verificação | Resultado |
| --- | --- |
| Origem comercial e imagem vigente | PASS |
| Build local e build na Hostinger com Central habilitada | PASS. A build local avisou sobre tamanho de chunk |
| RPC editorial em produção | PASS para anônimo rejeitado e usuário de teste sem escopo. 23 eventos e 18 tags confirmados por consulta agregada |
| PostgreSQL isolado | PASS para acesso por unidade, concorrência em duas sessões, restauração, publicação interna idempotente e rejeição de tags fora do contexto |
| Fila isolada | PASS para regras desligadas, corte temporal, duplicidade, consumo de crédito, horários TaxiDog, comprovante, remarcação e cancelamento |
| Worker recuperado | PASS em simulação de ticket, revogação, ausência de cobrança, agradecimento e resultado incerto |
| Regressões | PASS em Agenda, Financeiro, Pacotes, Contratos, Créditos, Mensageria, motor e CORS |
| Publicação no Coolify e aceite administrativo via navegador | BLOCKED pelo túnel. A imagem anterior continua servindo o domínio oficial |
| Migration editorial em produção | BLOCKED pela revisão automática. Necessita autorização específica |
| Automação nova e aprovação Meta | BLOCKED. Sem dispatcher ou nova aprovação verificada nesta execução |

As 17 definições de migrations e as capturas das Edges estão em [histórico recuperado](../../supabase/recovered/production/README.md). Identificadores Meta inseridos em quatro definições históricas ficaram omitidos. Nenhuma migration histórica foi reaplicada.
