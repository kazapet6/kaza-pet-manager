\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create schema auth;
create schema mensageria_interna;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema mensageria_interna to authenticated;
create table mensageria_interna.unidades(empresa_id uuid,unidade_id uuid,nome text,primary key(empresa_id,unidade_id));
create function mensageria_interna.whatsapp_administrar(uuid,uuid) returns boolean language sql as $$
  select auth.uid()='10000000-0000-0000-0000-000000000001'::uuid
    and $1='10000000-0000-0000-0000-000000000011'::uuid and $2='10000000-0000-0000-0000-000000000021'::uuid
$$;
create table mensageria_interna.whatsapp_comercial_config(empresa_id uuid,unidade_id uuid,ativo boolean,cliente_teste text);
create table public.mensageria_eventos_catalogo(codigo text primary key,label text,contexto text,status text,conectavel boolean,descricao text);
create table public.mensageria_variaveis_catalogo(codigo text primary key,label text,contextos text[]);
create table public.mensageria_modelos(id uuid,nome text,contexto text,codigo text);
create table public.mensageria_modelo_versoes(id uuid,modelo_id uuid,numero int,estado text,texto text);
create table public.mensageria_regras(evento_codigo text,nome text,ativo boolean,modelo_versao_id uuid);

\i /tmp/editor-base.sql
\i /tmp/editor-fix.sql
\i /tmp/editor-publica.sql

insert into auth.users values ('10000000-0000-0000-0000-000000000001'),('10000000-0000-0000-0000-000000000002');
insert into mensageria_interna.unidades values
 ('10000000-0000-0000-0000-000000000011','10000000-0000-0000-0000-000000000021','Unidade sintética'),
 ('10000000-0000-0000-0000-000000000011','10000000-0000-0000-0000-000000000022','Outra unidade');
insert into public.mensageria_variaveis_catalogo values
 ('NOME_TUTOR','Tutor',array['agenda']),('VALOR_PACOTE','Valor',array['pacotes']);

set role authenticated;
set request.jwt.claim.sub='10000000-0000-0000-0000-000000000002';
do $$
begin
  if jsonb_array_length(public.mensageria_editor_unidades_producao())<>0 then raise exception 'VISIBILIDADE_INDEVIDA'; end if;
end $$;
set request.jwt.claim.sub='10000000-0000-0000-0000-000000000001';
do $$
declare
  emp uuid:='10000000-0000-0000-0000-000000000011'; uni uuid:='10000000-0000-0000-0000-000000000021';
  outro uuid:='10000000-0000-0000-0000-000000000022'; res jsonb; base jsonb;
begin
  if jsonb_array_length(public.mensageria_editor_unidades_producao())<>1 then raise exception 'UNIDADE_NAO_LISTADA'; end if;
  begin
    perform public.mensageria_editor_producao(emp,outro,'consultar','{}');
    raise exception 'UNIDADE_ALHEIA_PERMITIDA';
  exception when insufficient_privilege then null;
  end;
  base:='{"evento_codigo":"AGENDAMENTO_REMARCADO","nome":"Modelo sintético","texto":"Olá, {{NOME_TUTOR}}","versao_esperada":0}';
  res:=public.mensageria_editor_producao(emp,uni,'salvar_rascunho',base);
  if res->>'versao'<>'1' then raise exception 'VERSAO_INICIAL'; end if;
  begin
    perform public.mensageria_editor_producao(emp,uni,'salvar_rascunho',base);
    raise exception 'SOBRESCRITA_DESATUALIZADA';
  exception when serialization_failure then null;
  end;
  res:=public.mensageria_editor_producao(emp,uni,'publicar_internamente',base||'{"versao_esperada":1}');
  if res->>'estado'<>'publicacao_interna' then raise exception 'PUBLICACAO_AUSENTE'; end if;
  perform public.mensageria_editor_producao(emp,uni,'publicar_internamente',base||'{"versao_esperada":1}');
  perform public.mensageria_editor_producao(emp,uni,'salvar_rascunho',base||'{"versao_esperada":1,"texto":"{{VALOR_PACOTE}}"}');
  begin
    perform public.mensageria_editor_producao(emp,uni,'publicar_internamente',base||'{"versao_esperada":2}');
    raise exception 'TAG_FORA_DE_CONTEXTO_PUBLICADA';
  exception when invalid_parameter_value then null;
  end;
  res:=public.mensageria_editor_producao(emp,uni,'historico_rascunhos',base);
  if jsonb_array_length(res)<>2 or res->0->>'versao'<>'2' or res->1->>'versao'<>'1' then raise exception 'HISTORICO_INCORRETO'; end if;
  perform public.mensageria_editor_producao(emp,uni,'salvar_rascunho',
    base||jsonb_build_object('versao_esperada',2,'texto',res->1->>'texto'));
  res:=public.mensageria_editor_producao(emp,uni,'consultar','{}');
  if (res->'rascunhos'->0->>'versao')::int<>3 or res->'publicacoes_internas'->>'AGENDAMENTO_REMARCADO'<>'1' then
    raise exception 'VERSAO_RESTAURADA_OU_PUBLICACAO_INCORRETA';
  end if;
end $$;
reset role;
select count(*)=1 as publicacao_idempotente from mensageria_interna.whatsapp_editor_publicacoes;
select not has_function_privilege('anon','public.mensageria_editor_producao(uuid,uuid,text,jsonb)','execute') as anon_bloqueado;
