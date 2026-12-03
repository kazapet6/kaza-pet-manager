# Cadastro rápido e sincronização da Agenda

A candidata independente está na branch `codex/cadastro-rapido-comercial-20261203`, baseada em `099765f`. O código validado termina em `f896ba7`. O trabalho também segue preservado na branch da Fase 2. O diff da candidata contém cadastro, Agenda, uma migration nova e duas cópias históricas. O Direct Send fica fora da publicação.

## Catálogo e concorrência

A busca anterior cortava a lista em oito resultados. O catálogo também não se atualizava entre dispositivos e uma resposta antiga podia substituir um cadastro salvo durante a leitura. A contagem atual de produção, 332 clientes e 381 pets, não demonstra truncamento pelo limite padrão da API. A paginação protege o crescimento do catálogo. A busca atual ordena correspondências exatas primeiro e prioriza cadastros recentes entre resultados equivalentes. O contexto atualiza a lista após gravar e ao abrir a Agenda, sincroniza abas do mesmo navegador e atualiza em segundo plano a cada 20 segundos enquanto a aba está visível.

O formulário tradicional e o rápido reconhecem WhatsApp equivalente com ou sem DDI. Ambos mostram os tutores existentes e oferecem confirmação explícita de telefone compartilhado. A migration nova `20261203001500_proteger_whatsapp_clientes.sql` serializa gravações por número normalizado e mantém a data da exceção quando confirmada. Cadastros históricos permanecem intactos.

## Evidências

- PASS no build com configuração sintética e nas 35 suítes automatizadas da candidata. A suíte de Novo Agendamento inclui busca por código, telefone com DDI, nomes parciais, prioridade de cadastro recente e leitura acima de 1.000 registros.
- PASS no Chrome com a API simulada para cadastrar em Clientes, atualizar a busca já preenchida da Agenda em outra aba, selecionar o tutor pelo WhatsApp duplicado e encontrá-lo pelo código na mesma aba.
- PASS em transação autenticada no Supabase `kaza-whatsapp-homologacao-20261117` para inserir e ler cliente e pet vinculados, recusar WhatsApp equivalente e aceitar exceção explícita. O teste confirmou que NULL não autoriza compartilhamento.
- PASS na concorrência de duas transações de homologação para o mesmo telefone. Uma gravou, a outra recebeu `CLIENTE_WHATSAPP_DUPLICADO`. O cadastro e a chave sintéticos persistidos foram removidos.
- A aplicação em homologação foi registrada nas versões `20261203122457`, `20261203122547` e `20261203122931`. A candidata contém a versão consolidada. A primeira tentativa sintética expôs uma variável ambígua no trigger, corrigida e retestada.
- BLOCKED no percurso hospedado completo de serviços, confirmação do agendamento e comprovante. A homologação consultada não tem a fila nem a RPC de transição comercial necessárias para verificar o comprovante. As suítes locais do motor e da confirmação passaram. Nenhuma mensagem foi enviada nesta validação.

## Estado das automações

A migration recuperada `20261203000654_whatsapp_eventos_transacionais_envio_24h.sql` confere por MD5 `60840f8f3f78b3a0dd4fdd0fed649e84`. As cinco regras comerciais consultadas estavam ativas de 00h a 24h e as cobranças ativas eram zero. A remarcação verificada teve uma tentativa e webhooks assinados de entrega e leitura com WAMID e conta correspondentes. O hash de destinatário diverge e a tentativa ainda aparece como `aceita` internamente. As consultas de produção foram somente leitura.

## Implantação e rollback

1. Concluir o teste hospedado com dados fictícios numa base de homologação que inclua a fila e as dependências da Agenda. Manter o transporte para a Meta desativado e verificar que a confirmação gera um único comprovante enfileirado.
2. Após autorização do proprietário, registrar o digest em execução no Coolify e preparar a imagem do frontend com o `Dockerfile.production` e os parâmetros do recurso comercial existente. Aplicar somente a migration nova de proteção de WhatsApp, após revisar os locks e a compatibilidade do esquema. As migrations recuperadas de 24h são histórico e já estão aplicadas.
3. Implantar o frontend no recurso Hostinger VPS + Coolify e conferir `/healthz`, login, Agenda em cards e os fluxos de cadastro. Preservar o worker comercial, sua configuração, a página de Natal e as regras de cobrança.
4. Em caso de regressão de frontend, voltar ao digest anterior e validar novamente. Preservar os cadastros gravados. Em caso de regressão de banco, avaliar correção compensatória ou desativação do trigger com autorização específica, preservando o histórico e as janelas da mensageria.
