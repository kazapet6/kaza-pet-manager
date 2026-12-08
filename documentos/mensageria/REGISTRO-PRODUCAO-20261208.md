# Registro do que está em produção (Supabase `fdnjhnzigveoypdkdwkq`), conferido em 08/12/2026

Só leitura. Nada foi aplicado em banco nenhum. Os arquivos citados são **registro**: não devem ser executados.
Comparação feita pela impressão digital (MD5) do SQL guardado em `supabase_migrations.schema_migrations`, ignorando espaços e quebras de linha no fim.

## Migrations de 30/11 a 08/12 e onde estão no Git

| Versão em produção | Nome | Arquivo no Git | Resultado |
|---|---|---|---|
| 20261130125448 a 20261130133753 (11) | whatsapp_… | `supabase/recovered/production/` | já estavam no Git (não reconferidas uma a uma nesta rodada) |
| 20261130153909 | natal_2026_fila_temporaria_isolada | `supabase/recovered/production/` | **novo**, lido de produção |
| 20261130160857 | natal_2026_calendario_especial | `supabase/recovered/production/` | **novo**, lido de produção |
| 20261202232955, 20261203000654 | comprovantes e eventos 24h | `supabase/recovered/production/` | já estavam no Git |
| 20261203121150 | whatsapp_primeiro_nome_tutor | `supabase/recovered/production/` | **novo**, lido de produção |
| 20261203221200 | proteger_whatsapp_clientes | `supabase/migrations/20261203001500_proteger_whatsapp_clientes.sql` | **texto idêntico**, mas com **outro número de versão** no Git |
| 20261203225132, 20261203225318 | vincular novos clientes; salvar cliente com consentimento | `supabase/migrations/` | já estavam no Git |
| 20261203231458 | consentimento_operacional_automatico_cadastro | `supabase/recovered/production/` | **idêntico** ao da branch `fix/consentimento-cadastro-whatsapp-20261203` |
| 20261204134210 | pacotes backend homologado, sem ativação | `supabase/migrations/` | já estava no Git |
| 20261204152736 | whatsapp_relatorio_posicao_ciclo | `supabase/recovered/production/` | **idêntico** ao arquivo `candidatas/` da branch `fix/relatorio-posicao-ciclo-20261204` |
| 20261208113358 | whatsapp_confirmacao_taxidog_integrada_20261208 | `supabase/recovered/production/` | **diferente** do rascunho da branch `fix/whatsapp-confirmacao-taxidog-20261208`; vale o de produção |
| 20261208113416 | whatsapp_confirmacao_taxidog_ajustes_snapshot_20261208 | `supabase/recovered/production/` | **novo**, lido de produção |
| 20261208113425 | whatsapp_taxidog_reserva_referencia_20261208 | `supabase/recovered/production/` | **novo**, lido de produção |

### TaxiDog: o que diferia

O rascunho da branch (`20261208083200_…`, 1 arquivo) foi **substituído por 3 migrations** em produção. Em produção:
- a troca do texto do horário (`hora_rotulo`) é feita junto com a função do convite;
- a função `mensageria_comercial_reservar` também passa a usar a referência do TaxiDog;
- o clique de confirmação compara com o início da janela de busca.

O rascunho `20261208083200_whatsapp_confirmacao_taxidog_integrada.sql` fica só como histórico da tentativa. **Não aplicar.**

## Funções de borda (versão publicada em 08/12/2026 e código no Git)

| Função | Versão | Código no Git |
|---|---|---|
| consumidor-whatsapp-producao | 14 | igual (mesma impressão digital da cópia de 30/11) |
| enviar-whatsapp-producao | 15 | igual |
| mensageria-templates-meta | 5 | igual |
| webhook-whatsapp | 33 | igual |
| whatsapp-comercial-worker | 2 | igual |
| agendador-whatsapp-piloto | 2 | cópia de 28/11 em `supabase/recovered/production/edge/agendador-whatsapp-piloto-v2/`; mesma estrutura (comparado por trechos, não byte a byte) |
| natal-2026-pedidos | 1 | **novo**: `supabase/functions/natal-2026-pedidos/index.ts` (lido de produção) |

Nenhum segredo está nesses arquivos: as chaves são lidas do ambiente (`Deno.env.get`).
