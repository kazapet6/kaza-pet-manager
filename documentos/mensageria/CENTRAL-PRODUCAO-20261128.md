# Central de Mensageria em produção

## Base e operação observadas

A resposta HTTPS de `app.kazapetcare.com.br` coincidiu byte a byte com o HTML do contêiner administrado pelo Coolify antes da atualização. A imagem anterior tinha o rótulo OCI `78a80a8c1e3880d646e68a8ae65abb5c1fe4b3cc`. Essa revisão permanece disponível para rollback.

O cron `kazapet-whatsapp-comercial` estava ativo a cada 10 segundos. O Supabase confirmou uma unidade comercial ativa e zero configurações de cobrança ativas. O worker v1, o webhook v33 e os demais componentes da operação não foram reimplantados.

## Editor

A candidata `1d367404b5616bb22750103c94da4d7edbf45d19` foi construída na Hostinger com `Dockerfile.production` e publicada no recurso comercial do Coolify. O HTTPS e o healthcheck públicos retornaram 200. O asset `/assets/index-Ch1Fn45M.js` contém referência à RPC do editor e ao Supabase de produção. Na sessão administrativa, foram verificadas as cinco abas, a leitura do histórico e a Agenda em cards.

A publicação interna tem tabela privada, registro por versão e checagem de texto e tags. Ela não escreve em regras de envio nem substitui um modelo da Meta. Após autorização específica, a migration `mensageria_historico_publicacao_interna` foi aplicada e registrada pelo Supabase como `20261128181824`. A tabela ficou com RLS, duas chaves estrangeiras validadas e acesso direto revogado. A contagem e a assinatura dos rascunhos antes e depois coincidiram. A publicação e a restauração foram testadas com dados sintéticos na base isolada.

O túnel foi restabelecido e o Compose validado no Coolify. A atualização trocou a referência da imagem para `kaza-comercial:1d36740-central`. Domínio, porta e política de usar o artefato local foram preservados. Para reverter o frontend, restaurar somente `kaza-comercial:78a80a8-preview` no mesmo Compose e reiniciar o recurso. Em caso de reversão editorial, preservar as tabelas e os rascunhos. O cron executou 18 vezes com sucesso e nenhuma falha nos três minutos observados após a publicação.

## Base das próximas automações

Há uma fila privada em desenvolvimento sem regras ativas nem dispatcher. O comprovante e a confirmação são eventos independentes. A confirmação tem modos imediata, véspera, mesmo dia e antecedência com janela de envio. Remarcações invalidam a confirmação anterior e cancelamentos invalidam a vigente. A regra se abstém de enfileirar confirmação na unidade enquanto a configuração comercial atual está ativa. O comprovante preserva o código legado `NOVO_AGENDAMENTO`, usado pelo convite em execução.

O produtor de resumo usa a visão comercial de créditos, exige o serviço de banho configurado por ID, conta consumo efetivo e ignora serviços diferentes. Os snapshots separam início e fim de coleta TaxiDog do horário operacional do atendimento. Foram acrescentados produtores de remarcação e cancelamento e valores de catálogo para as novas tags. A migration de automações permanece no repositório e fora de produção.

Ainda faltam consumidor generalizado, painel de configuração por evento, gestão de consentimento na interface, sincronização da aprovação de templates na Meta, lembretes e demais eventos comerciais. Antes de qualquer entrega, o consumidor deve revalidar o consentimento, a versão da regra, a situação da ocorrência e a coexistência com a configuração comercial atual. O portal de autoagendamento, o prazo comercial por data e a assinatura ilimitada ainda precisam de fontes autoritativas. Nenhum template existente foi substituído.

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
| Publicação no Coolify e acesso administrativo via navegador | PASS. Histórico em leitura e visualização em cards |
| Migration editorial em produção | PASS. Versão `20261128181824`, permissões, RLS e integridade confirmadas |
| Automação nova e aprovação Meta | BLOCKED. Sem dispatcher ou nova aprovação verificada nesta execução |

As 17 definições de migrations e as capturas das Edges estão em [histórico recuperado](../../supabase/recovered/production/README.md). Identificadores Meta inseridos em quatro definições históricas ficaram omitidos. Nenhuma migration histórica foi reaplicada.
