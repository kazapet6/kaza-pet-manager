# Candidata do WhatsApp de produção — 28/11/2026

## Base e hospedagem

A Vercel lista o deploy comercial de produção READY `dpl_ASie9k4ZbDY6qkuQst9XmWp5WzJG` em `release/comercial-essencial-20261126` (`a9bfd7f`). O domínio do projeto inclui `kaza-pet-manager.vercel.app`. A consulta de aliases não confirmou o destino ativo desse domínio. O commit comercial é ancestral de `9773618`, base da candidata. A cópia ainda contém alterações HML posteriores, que exigem homologação da aplicação completa.

No Coolify, o recurso de produção inspecionado serve páginas legais com `/legal/Dockerfile`. O recurso HML continua independente. Para homologar a substituta, criar um terceiro recurso com contexto raiz, `/Dockerfile.production`, porta interna 80 e rota de saúde `/healthz`. Usar URL canônica do Supabase de produção e a chave pública obtida no projeto oficial. O Dockerfile mantém os controles de HML desativados. O healthcheck verifica o Nginx e a presença do HTML. Validar autenticação e leituras reais separadamente, sem mudar DNS ou substituir a Vercel.

O pacote ainda não é elegível para promoção. Antes da migração de tráfego, verificar em URL paralela e com HTTPS a agenda em cards, as rotas de agendamento, pagamentos, créditos e contratos e as origens permitidas pelas Edges. A cópia de integração contém mudanças operacionais posteriores à revisão da Vercel. Verificar a diferença por fluxo e conservar a Vercel disponível até aceite e autorização expressa.

## Consumidor

A migration `20261128112817_consumidor_whatsapp_producao.sql` é incremental e depende da fundação de mensageria e do webhook já existentes em produção. Aplicá-la individualmente, após validar o backup. A migration concede atualização de colunas de processamento ao papel de serviço. As RPCs usam o papel chamador, caminho de busca vazio e permissões explícitas. As políticas RLS existentes permanecem em vigor.

Cada chamada autenticada seleciona um UUID específico. O banco verifica assinatura registrada e exige WABA, telefone e evento dentro do mesmo objeto Meta persistido. O lock da linha com `SKIP LOCKED` evita avanço duplo. A tentativa candidata deve ter o escopo Meta completo, estar registrada como enviada e pertencer a um evento com empresa e unidade. A correlação pendente recebe backoff manual e, após cinco tentativas no ciclo, fica disponível para triagem administrativa. O operador pode reprocessar apenas correlações pendentes que atingiram o limite, preservando o histórico. Correlações de tentativas legadas sem escopo ficam pendentes. Eventos cujos payloads expiraram precisam de evidência assinada recuperável para reavaliação.

Texto comum encerra a etapa de inbox sem mudar o atendimento. Cliques e outros tipos ficam pendentes para implementação posterior. Status entregue/lido é monotônico e status tardio não regride a projeção. O teste isolado cobre dados sintéticos e grants. A concorrência com múltiplas conexões e as permissões efetivas em um ambiente Supabase com a estrutura comercial completa ainda requerem homologação.

A Edge `consumidor-whatsapp-producao` exige `WHATSAPP_CONSUMIDOR_PRODUCAO_MANUAL=true`, segredo exclusivo e IDs Meta oficiais configurados. Manter a flag ausente ou falsa na primeira publicação. Deploy com verificação de JWT habilitada. Os logs do executor autorizado precisam identificar o operador que solicitou um reprocessamento. Esta versão entrega autenticação de serviço e histórico por item, sem identidade individual no banco. Agendador e transporte comercial continuam desabilitados.

## Envio e Central

O adaptador de convite valida categoria, aprovação, idioma, posições das quatro variáveis e os dois botões quick reply. O teste usa uma definição sintética do template. Obter `components` do template oficial pela credencial autorizada já existente e conferir a ordem dos botões antes de qualquer teste externo. A preparação aceita somente o número pessoal explicitamente permitido pelo backend.

Faltam a reserva e finalização da outbox de produção, o POST real à Meta, a reconciliação de resultados incertos, a ativação dos links de confirmação, a transição autoritativa da Agenda, o agradecimento, a Central de produção, os lembretes e as cobranças. A Central HML permanece isolada. A correlação da migration exige que a futura outbox grave o WAMID opaco e os identificadores Meta no mesmo commit da tentativa aceita. Um resultado incerto deve permanecer bloqueado para reconciliação, sem reenvio automático.

## Backup e restauração

No painel Supabase do projeto `fdnjhnzigveoypdkdwkq`, abrir Connect e copiar somente host, porta e usuário. Baixar a CA nas configurações do banco. A conexão direta usa `db.fdnjhnzigveoypdkdwkq.supabase.co:5432` com usuário `postgres`. O Session Pooler em 5432 usa `postgres.fdnjhnzigveoypdkdwkq` e o host exato indicado no painel. O host direto respondeu em IPv6 com rejeição da senha salva. Hosts de Session Pooler da região responderam em IPv4, mas a CA padrão não validou o certificado. Isso ocorreu antes da autenticação.

Execute localmente `scripts/backup-producao-privado.ps1` com o host e caminho da CA. A senha é solicitada privadamente. Começar com `-SomenteVerificar`. O script usa `verify-full` em 5432 e uma consulta somente leitura para conferir a base e o esquema. Sem a opção de verificação, gera dump lógico, papéis sem senhas, índice do arquivo e hashes em uma pasta privada em LocalAppData. O plano Free permite dump manual. O inventário histórico de 68 tabelas não é a referência de completude.

Antes de aprovar o backup, conferir hashes, disponibilidade de papéis e extensões e restaurar em projeto Supabase descartável compatível, com a restauração apontando inequivocamente para o alvo isolado. A documentação oficial descreve o fluxo para bases gerenciadas. O dump nativo exige revisão das definições de papéis e objetos gerenciados antes da restauração. Verificar tabelas, contagens, FKs, funções, gatilhos, grants, RLS e login com uma conta de teste adequada. Dados de autenticação têm o mesmo nível de proteção do dump. Inventariar e validar à parte objetos físicos do Storage, Edges e versões, configuração Auth/OAuth, webhooks, cron externo, secrets por nome e integrações Meta. O manifesto e o ensaio de restauração são requisitos distintos.

- Documentação de backup e restauração: https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore
- Conexão e TLS: https://supabase.com/docs/guides/database/connecting-to-postgres

## Implantação e rollback

1. Validar restauração do backup e homologar a instalação da migration em uma cópia compatível. Testar grants e concorrência com múltiplas sessões.
2. Validar o artefato de frontend em recurso Coolify independente com URL paralela. Usar o build log para identificar o commit e repetir E2E dos fluxos comerciais.
3. Com envios e agendadores desabilitados, aplicar a migration específica e publicar a Edge com a flag manual falsa. Verificar ausência de alterações comerciais e smoke test de autorização.
4. Após validação de escopo e autorização operacional, habilitar temporariamente o consumo manual e testar um UUID por vez. Uma atualização sem tentativa correlacionada deve permanecer rastreável. Implantação de tráfego e ativação comercial exigem o restante do fluxo e aceite.
5. Em regressão, desabilitar o executor manual e remover a Edge da operação. Revogar `EXECUTE` das duas RPCs de `service_role` como contenção adicional. Preservar colunas e histórico para auditoria. A reversão física da estrutura só cabe após avaliar a existência de dados e validar o procedimento de restore.
6. Desativar o recurso paralelo se necessário. Caso o tráfego já tenha migrado por autorização posterior, reverter o roteamento para o deployment verificado da Vercel. Manter o recurso legal e HML independentes.
