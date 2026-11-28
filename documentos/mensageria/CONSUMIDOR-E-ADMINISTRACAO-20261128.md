# Consumo da fila e administração da Central

O consumidor novo tem allowlist própria para comprovante, resumo de uso, remarcação e cancelamento. Ele consulta aprovação e conteúdo da versão posicional e utilitária na Graph API, formata os parâmetros a partir do snapshot, revalida o destinatário e registra uma tentativa antes do POST. A reserva é exclusiva. Uma resposta 429 é reprogramada com limite de três tentativas. Um resultado incerto permanece bloqueado para reenvio e pode ser reconciliado por recibo autenticado, WABA, Phone Number ID, destinatário e identificador opaco da tentativa.

O worker novo exige flag própria, segredo separado e JWT no gateway. Ainda não foi publicado. Confirmação, agradecimento, lembretes, TaxiDog interativo e cobrança não podem ser enviados por esta Edge. A integração dos botões e o corte entre consumidores precisam de validação separada.

As migrations isolam a configuração e as tabelas dos gatilhos comerciais. O painel de administração permite preparar conteúdo posicional, mapear a versão publicada ao template, configurar janela e antecedência, consultar destinatários da unidade e registrar evidência de autorização ou revogação. Essas operações permanecem indisponíveis no site enquanto o backend correspondente estiver fora de produção. A verificação ao vivo encontrou seis números inválidos e um cadastro não autorizado que coincide com um destinatário histórico. Nenhum identificador pessoal foi incluído no relatório.

## Estado de implantação

- `mensageria-templates-meta` v1 está ativa com JWT. É uma consulta, protegida pelo escopo do editor e pela origem oficial, e não tem chamada de escrita na Meta.
- O Supabase retornou 204 para o preflight da origem oficial e 401 sem sessão. A aprovação continua sendo o valor retornado pela Meta. A versão em português e os parâmetros posicionais precisam ser conferidos antes de ativar cada regra.
- A revisão automática recusou a migration que cria a fila e funções auxiliares por exigir autorização específica para DDL de produção. A fila, a administração e os gatilhos novos dependem dessa instalação. O cron e o worker comercial v1 permaneceram ativos e nenhuma configuração de cobrança foi alterada.

## Ensaios

- PostgreSQL sem rede. Permissões, regras salvas desligadas, telefones inválidos e coincidentes, duas sessões disputando a mesma ocorrência, retomada antes do POST, revogação no último check, backoff 429, resultado incerto e recibos com e sem assinatura.
- Edges com transporte simulado. Acesso escopado, aprovação pendente, mapeamento de parâmetros, dados ausentes e ausência de envio com a flag desligada.
- Build comercial, Agenda, Mensageria e CORS.

## Ordem de uma eventual instalação do backend

Após aprovação específica, instalar as migrations de tabelas e snapshots, consumidor e administração. Os gatilhos foram separados e devem permanecer fora da janela administrativa. Validar as permissões do administrador, manter regras sem `lote_ativo_desde` e confirmar que o agendador comercial continua na v1. Antes de ativar envio, testar o produtor e o consumidor para cada evento, conferir os templates oficiais e revalidar a coexistência com o worker comercial.
