create or replace function mensageria_interna.whatsapp_programar_confirmacao_comercial(p_criacao timestamptz,p_referencia timestamptz)
returns timestamptz language sql immutable set search_path='' as $$
 select case
 when p_criacao is null or p_referencia is null or p_referencia-p_criacao<interval '3 hours' then null
 when (p_criacao at time zone 'America/Sao_Paulo')::date=(p_referencia at time zone 'America/Sao_Paulo')::date then p_referencia-interval '3 hours'
 when p_criacao<=(((p_referencia at time zone 'America/Sao_Paulo')::date-1+time '18:00') at time zone 'America/Sao_Paulo') then (((p_referencia at time zone 'America/Sao_Paulo')::date-1+time '18:00') at time zone 'America/Sao_Paulo')
 when p_referencia>(((p_referencia at time zone 'America/Sao_Paulo')::date+time '08:00') at time zone 'America/Sao_Paulo') then (((p_referencia at time zone 'America/Sao_Paulo')::date+time '08:00') at time zone 'America/Sao_Paulo')
 else null end
$$;
