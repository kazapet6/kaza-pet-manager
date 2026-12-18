-- Desfaz a funcao e a tabela de auditoria do Remarcar com mudancas. Nao mexe em nenhum atendimento.
drop function if exists public.remarcar_com_mudancas_060(jsonb, jsonb, uuid[], uuid);
drop table if exists public.atendimento_remarcacao_mudancas_060;
