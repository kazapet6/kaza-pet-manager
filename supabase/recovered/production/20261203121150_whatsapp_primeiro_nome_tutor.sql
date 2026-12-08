create function mensageria_interna.whatsapp_primeiro_nome(p_nome text)
returns text language sql immutable security invoker set search_path = ''
as $nome$
  select case when token=upper(token) then initcap(lower(token)) else token end
  from (select coalesce(substring(p_nome from '[^[:space:]]+'),'cliente') as token) t
$nome$;
revoke all on function mensageria_interna.whatsapp_primeiro_nome(text) from public, anon, authenticated;
grant execute on function mensageria_interna.whatsapp_primeiro_nome(text) to service_role;
do $patch$
declare r record; d text; novo text; qtd integer;
begin
  for r in select * from (values ('public','mensageria_preparar_convite_producao','''tutor'',r.tutor','''tutor'',mensageria_interna.whatsapp_primeiro_nome(r.tutor)'),
('public','mensageria_programar_lembretes_producao','''tutor'',tutor','''tutor'',mensageria_interna.whatsapp_primeiro_nome(tutor)'),
('public','mensageria_enfileirar_agradecimento_producao','''{NOME_TUTOR}'',cli.nome','''{NOME_TUTOR}'',mensageria_interna.whatsapp_primeiro_nome(cli.nome)'),
('public','mensageria_revalidar_cobranca_producao','''NOME_TUTOR'',r.tutor','''NOME_TUTOR'',mensageria_interna.whatsapp_primeiro_nome(r.tutor)'),
('mensageria_interna','whatsapp_outbox_transicao','''NOME_TUTOR'',c.nome','''NOME_TUTOR'',mensageria_interna.whatsapp_primeiro_nome(c.nome)'),
('public','mensageria_comercial_reservar','update public.mensageria_mensagens set status=''processando'',updated_at=clock_timestamp() where id=m.id;','if m.whatsapp_envio->>''kind''=''confirmacao'' and jsonb_typeof(m.whatsapp_envio#>''{valores,tutor}'')=''string'' then
    m.whatsapp_envio:=jsonb_set(m.whatsapp_envio,''{valores,tutor}'',to_jsonb(mensageria_interna.whatsapp_primeiro_nome(m.whatsapp_envio#>>''{valores,tutor}'')),false);
  end if;
  update public.mensageria_mensagens set status=''processando'',updated_at=clock_timestamp(),whatsapp_envio=m.whatsapp_envio where id=m.id;'),
('public','mensageria_reservar_whatsapp_producao','update public.mensageria_mensagens set status=''processando'', updated_at=clock_timestamp() where id=m.id;','if m.whatsapp_envio->>''kind''=''confirmacao'' and jsonb_typeof(m.whatsapp_envio#>''{valores,tutor}'')=''string'' then
    m.whatsapp_envio:=jsonb_set(m.whatsapp_envio,''{valores,tutor}'',to_jsonb(mensageria_interna.whatsapp_primeiro_nome(m.whatsapp_envio#>>''{valores,tutor}'')),false);
  end if;
  update public.mensageria_mensagens set status=''processando'',updated_at=clock_timestamp(),whatsapp_envio=m.whatsapp_envio where id=m.id;')) as v(esquema,funcao,antes,depois) loop
    select count(*) into qtd from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=r.esquema and p.proname=r.funcao;
    if qtd<>1 then raise exception 'Funcao ausente ou ambigua: %',r.funcao; end if;
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname=r.esquema and p.proname=r.funcao;
    if (length(d)-length(replace(d,r.antes,'')))/length(r.antes)<>1 then raise exception 'Ancora inesperada: %',r.funcao; end if;
    novo:=replace(d,r.antes,r.depois);
    execute novo;
  end loop;
  if mensageria_interna.whatsapp_primeiro_nome('Aline de Oliveira Souto Lopes') is distinct from 'Aline'
    or mensageria_interna.whatsapp_primeiro_nome(E'  JOÃO\tDA SILVA ') is distinct from 'João'
    or mensageria_interna.whatsapp_primeiro_nome('Ana-Maria Silva') is distinct from 'Ana-Maria'
    or mensageria_interna.whatsapp_primeiro_nome('Maria') is distinct from 'Maria'
    or mensageria_interna.whatsapp_primeiro_nome('   ') is distinct from 'cliente'
    or mensageria_interna.whatsapp_primeiro_nome(null) is distinct from 'cliente'
  then raise exception 'Teste de primeiro nome falhou'; end if;
end
$patch$;
