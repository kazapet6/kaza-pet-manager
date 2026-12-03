# Candidata de cadastro rápido na Agenda

Branch `codex/whatsapp-fase2-20261130` no checkout `.fase2-checkpoint`. O commit `2929df0` incorpora seletivamente `07a1cb7dbc5f9c8a793ef82f232e4eea32994dc0`. O commit `5e0e451` preserva o rascunho ao selecionar novamente o mesmo tutor e acrescenta verificações de normalização do WhatsApp.

O cadastro abre dentro do novo agendamento. Salvar um tutor novo abre o editor com o vínculo fixado. Salvar o pet avança para serviços. Para um tutor existente, o mesmo editor abre na etapa de escolha do pet. O formulário mostra cadastros com WhatsApp equivalente e cada editor trava submissões repetidas enquanto a gravação está em andamento. A confirmação continua pelo motor e pela Edge oficiais.

## Comprovantes em produção

O commit `281f0c7` recupera `20261202232955_whatsapp_comprovantes_agendamento_envio_24h`, conferida com o histórico por MD5 `b314356ff8d72d8694451826aeee7e03`. A verificação de produção foi somente leitura e mostrou as duas regras ativas, normal e TaxiDog, das 00h às 24h. A janela permite enviar sem esperar pelo horário comercial. A migration histórica permanece em `supabase/recovered/production`.

Desde o registro da migration, a consulta encontrou três comprovantes normais e oito TaxiDog com WAMID. O estado interno consultado não confirmou entrega ou leitura dessas tentativas.

## Validação realizada

- Chrome desktop (1440 × 900) e tablet emulado com toque (820 × 1180) passaram com os componentes reais e persistência simulada, sem rede externa. O teste cobriu cliente novo, abertura e vínculo automáticos do pet, avanço aos serviços, pet para tutor existente, WhatsApp equivalente, dois submits com uma única gravação e ausência de overflow horizontal.
- Build com configuração sintética aprovado. As 35 suítes automatizadas passaram, incluindo 79 testes de Novo Agendamento e seis de submissão de pet. O Motor oficial e a confirmação Edge têm regressões locais. A criação completa de um agendamento com persistência no Supabase de homologação e o teste em tablet físico permanecem pendentes.

## Publicação na Hostinger e rollback

1. Fixar o SHA da candidata aprovada e registrar o digest da imagem em execução no Coolify. Preservar a imagem atual para rollback.
2. Preparar uma imagem somente do frontend pelo `Dockerfile.production`, usando os argumentos validados do recurso comercial existente. Conferir `/healthz` no ambiente de validação e testar o fluxo com dados sintéticos. A funcionalidade de cadastro rápido usa as APIs já existentes. A publicação do frontend pode ocorrer independentemente da liberação de Direct Send.
3. Após autorização, promover a imagem no recurso comercial existente. Conferir login, Agenda em cards, abertura do cadastro e leitura de comprovantes. Manter as configurações atuais de cobrança e mensageria e o recurso independente de Natal.
4. Se houver regressão, restaurar o digest do frontend anterior no Coolify e conferir a saúde e a Agenda. Os cadastros já confirmados devem ser preservados. A janela de 24h dos comprovantes já está aplicada e continua válida durante o rollback.

A aprovação da homologação integrada e a autorização do proprietário são condições para publicação.
