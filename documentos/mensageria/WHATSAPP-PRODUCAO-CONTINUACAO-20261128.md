# WhatsApp de produção — continuação da candidata

## Estado

A candidata preserva os quatro commits até `abe4f32`. Esta revisão é parcial. A verificação usou build local, rede simulada e PostgreSQL WASM isolado. Nenhuma migration, Edge, alteração de infraestrutura ou envio foi executado em produção.

| Área | Entregue nesta revisão | Pendente |
|---|---|---|
| Outbox | Reserva com lock de linha e SKIP LOCKED, tentativa durável, escopo da mensagem, WAMID, recuperação de reserva abandonada, backoff para 429 e reconciliação por callback assinado | Sessões concorrentes reais e homologação contra o esquema comercial integral |
| Envio | Edge piloto com janela explícita, um destinatário autorizado, vínculo do sender com WABA, aprovação do template na Graph API e agradecimento contextual dentro de 24 horas | Verificação da configuração real e do contrato de callbacks na conta oficial |
| Confirmação | Convite ligado à agenda, snapshots de início e chegada, hash do botão, checagem do remetente e WAMID, transição por `alterar_status_atendimento_com_creditos` e criação de agradecimento se houver regra publicada | Exercitar o RPC comercial real, configurar regra e modelo de agradecimento e testar todos os estados de remarcação e expiração |
| Central | Consulta real das solicitações de confirmação pela RPC de produção, com escopo da unidade e status Meta | Editor, templates, publicação, configuração da Central, auditoria completa, reprocessamento pela UI e integrações de contratos e financeiro |
| Lembretes | Agendamento **de uma solicitação por mensagem**, por antecedência, véspera ou mesmo dia. Usa São Paulo, janela permitida e invalidação de convites obsoletos | Múltiplos lembretes para um atendimento, rotas administrativas e reagendamento automático de uma nova mensagem |
| Cobranças | Nenhum produtor nem caminho de envio financeiro ativado | Integração com saldo autoritativo, ciclos, pagamentos, créditos e cancelamentos, além de templates aprovados e teste concorrente com pagamentos |

O clique Remarcar não altera a agenda. A reserva de uma mensagem que sofreu timeout ou cuja finalização não foi persistida nunca é reciclada automaticamente. Quando há status Meta assinado, scoped e com callback opaco da própria tentativa e destinatário compatível, a reconciliação grava o WAMID. Se o identificador for ambíguo ou o callback estiver ausente, a tentativa permanece incerta. Logs do worker contêm etapa, código HTTP e hora.

## Verificação

- As três migrations da candidata foram executadas em conjunto no PostgreSQL WASM em fixture sintética. Verificados convite, isolamento de reserva, clique de outro número, repetição de clique, agradecimento único, timeout sem reenvio, reconciliação por status assinado, lembrete suspenso e cancelamento de lembrete desatualizado.
- Testes do transporte e da Edge usaram fetch simulado. Verificados bloqueio por flag, retorno da Meta, recusa 4xx, 429, timeout e sucesso sem WAMID. Nenhum acesso à Graph API de envio foi feito.
- TypeScript em modo estrito passou para os handlers. A build de produção passou com a Central habilitada para dados sintéticos e sem padrões de credenciais privilegiadas no artefato. O aviso de tamanho do chunk permanece.
- Passaram 72 casos de status, 36 de observações, 17 de recebimento e 15 de retirada de adicional.
- PostgreSQL 17 nativo recusou bind IPv4 e Unix local. Os testes foram executados em uma sessão WASM. O efeito de SKIP LOCKED, o recovery de crash e interações com o RPC comercial ainda precisam de verificação em múltiplas sessões nativas.
- Os dois contextos Docker locais não encontraram o daemon, e WSL negou acesso. Imagem, inicialização, fallback SPA e healthcheck permanecem sem teste de contêiner.

## Implantação controlada

1. Obter a CA pela seção SSL das configurações de banco do Supabase; copiar o host e usuário do painel Connect. Usar o procedimento privado de backup já registrado na candidata, validar em modo de leitura com `verify-full` e restaurar em alvo isolado. Não usar as migrations HML na base comercial.
2. Ensaiar individualmente, nesta ordem, `20261128112817_consumidor_whatsapp_producao.sql`, `20261128114106_outbox_worker_whatsapp_producao.sql` e `20261128114405_confirmacao_whatsapp_producao.sql`. Usar papéis reais do Supabase, fixtures separadas por empresa e sessões concorrentes. A reserva da segunda migration usa a política de horários criada pela terceira. Publicar as duas em conjunto antes de qualquer worker.
3. Criar recurso paralelo no Coolify. Build com `Dockerfile.production`, porta 80, `/healthz` e Supabase de produção. Testar rota inicial e profunda, assets, login e agenda em cards. Manter Vercel, páginas legais e HML disponíveis.
4. Publicar Edges de consumo e envio com verificação de JWT habilitada, credenciais somente no servidor, flags manual/automática e envio piloto desligadas. Configurar empresa, unidade, membro de serviço autorizado, WABA e Phone Number ID explicitamente. Restringir a primeira autorização de envio a telefone pessoal previamente aprovado e prazo curto.
5. O processo Node `deploy/whatsapp-worker.mjs` pode rodar em processo dedicado no Coolify, separado do Nginx. Consumo e despacho têm flags independentes ausentes por padrão. O processo usa um JWT aceito pelo gateway e segredos de worker exclusivos. Na configuração desativada ele encerra sem rede.
6. A Central de leitura requer `VITE_MENSAGERIA_PRODUCAO_LEITURA=true`, UUIDs públicos de escopo e usuário autorizado. RLS e a RPC existente continuam fazendo a autorização efetiva. Habilitar somente depois da homologação da consulta real.

## Rollback

Desativar as flags do worker e das Edges. Suspender o serviço dedicado. Em incidente de acesso, revogar execução das RPCs novas de `service_role`. Preservar tentativas e mensagens para reconciliar antes de qualquer reenvio. Reverter a imagem do recurso paralelo pelo Coolify. Se o tráfego já tiver sido transferido em uma autorização posterior, conservar ou restaurar o apontamento à implantação Vercel previamente verificada. Reversão destrutiva de estrutura depende de backup restaurável e revisão do histórico criado.

Documentação oficial de conexão e certificado: https://supabase.com/docs/guides/database/connecting-to-postgres
