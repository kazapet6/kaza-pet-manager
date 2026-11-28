# Recuperação do backup e ensaio WhatsApp v3

## Backup verificado

Em 28/11/2026, o Session Pooler do projeto fdnjhnzigveoypdkdwkq aceitou a conexão com TLS verify-full e a CA oficial informada pelo proprietário. A primeira execução deixou um arquivo truncado. O script foi corrigido para registrar os erros privadamente e exigir a leitura integral do dump antes de gerar o manifesto.

A segunda execução produziu banco.dump, roles.sql sem senhas, toc.txt, logs e sha256.json. A ACL do diretório privado está protegida contra herança. Os seis hashes listados no manifesto foram recalculados e coincidiram. O dump contém 1.401.569 bytes. O SHA-256 do dump é AC1D929B119A68B57A75C94DBC06394D3AD2CBAAB48860BC2066111F92627A71.

## Restauração isolada

PostgreSQL 17.11 nativo em modo monousuário, sem socket de rede. A restauração carrega 131 blocos de dados e conclui sem erros. Os papéis foram representados com NOLOGIN e a opção no-owner foi usada no ensaio. Permanecem no dump, mas ficaram fora da restauração local, seis gatilhos de evento gerenciados e oito entradas relacionadas ao Vault. Objetos físicos de Storage e login via serviço Supabase não foram homologados.

A origem e a restauração coincidem em 128 tabelas, 134 rotinas, 109 triggers de tabela e 173 políticas. As assinaturas estruturais de tabelas e políticas coincidem. As rotinas têm a mesma assinatura após normalização de CRLF. Dois triggers da agenda têm as mesmas condições e habilitação, com reagrupamento de parênteses OR pelo PostgreSQL. As contagens e assinaturas agregadas de registros conferem para 10 atendimentos, 3 contratos, 3 ciclos, 2 recebimentos e 0 mensagens. Também conferem as contagens e assinaturas de IDs de Auth (3) e Storage (0). Nenhum registro individual foi publicado no relatório.

## Ensaio com a candidata

As cinco migrations da base v3 e as correções identificadas no ensaio foram carregadas numa cópia privada do banco restaurado. A base restaurada de referência ficou sem as migrations da candidata. O transporte Meta foi simulado. O script de ensaio exige a sessão explicitamente marcada como local, verifica que não há endereço de rede e reverte os dados sintéticos ao final.

- Cadastro sintético, convite, reserva única, aceitação simulada, persistência de dois cliques, execução da transição comercial da Agenda, confirmação e um agradecimento resolvido e registrado como aceito.
- Recebimento real no banco de teste de R$ 40 para um avulso de R$ 100, cobrança reservada de R$ 60, quitação pelo RPC financeiro 056 e cancelamento da cobrança na revalidação sem POST.
- O ensaio local corrigiu a resolução das tags do agradecimento e a geração em maiúsculas do código de publicação do modelo de cobrança. As suítes de consumidor, transporte e cobrança com rede simulada e a regressão SQL/TypeScript local passaram.
- O rollback do ensaio deixou zero registros do cliente sintético. Permanecem sem cobertura a concorrência PostgreSQL entre sessões nativas, a renovação completa e a implantação. Nenhuma migration ou ativação foi executada em produção.
