begin;
set local lock_timeout='2s';

-- Publicação editorial auditável. Nenhum catálogo de execução, regra ou fila é alterado.
create table mensageria_interna.whatsapp_editor_publicacoes (
  rascunho_id uuid primary key references mensageria_interna.whatsapp_editor_rascunhos(id) on delete restrict,
  operador_id uuid not null references auth.users(id) on delete restrict,
  publicada_em timestamptz not null default clock_timestamp()
);
alter table mensageria_interna.whatsapp_editor_publicacoes enable row level security;
revoke all on mensageria_interna.whatsapp_editor_publicacoes from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_editor_producao(p_empresa uuid, p_unidade uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare ev text; nome text; texto text; atual integer; esperado integer; v_contexto text; v_antes integer; novo mensageria_interna.whatsapp_editor_rascunhos%rowtype;
begin
 if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
   raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
 end if;
 if p_acao='consultar' then
   return jsonb_build_object(
    'eventos',(select coalesce(jsonb_agg(to_jsonb(e) order by e.contexto,e.label),'[]'::jsonb) from public.mensageria_eventos_catalogo e),
    'tags',(select coalesce(jsonb_agg(to_jsonb(v) order by v.label),'[]'::jsonb) from public.mensageria_variaveis_catalogo v),
    'rascunhos',(select coalesce(jsonb_agg(to_jsonb(r) order by r.evento_codigo),'[]'::jsonb) from (
      select distinct on (d.evento_codigo) d.id,d.evento_codigo,d.nome,d.texto,d.versao,d.criado_em from mensageria_interna.whatsapp_editor_rascunhos d
      where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade) order by d.evento_codigo,d.versao desc) r),
    'modelos_sistema',(select coalesce(jsonb_agg(to_jsonb(r) order by r.evento_codigo,r.nome),'[]'::jsonb) from (
      select rg.evento_codigo,rg.nome,rg.ativo,mo.nome modelo_nome,mo.contexto,mo.codigo modelo_codigo,
             v.numero,v.estado,v.texto from public.mensageria_regras rg
      join public.mensageria_modelo_versoes v on v.id=rg.modelo_versao_id join public.mensageria_modelos mo on mo.id=v.modelo_id
      where rg.nome='padrao_sistema') r),
    'publicacao_habilitada',true,
    'historico_rascunhos_habilitado',true,
    'publicacoes_internas',(select coalesce(jsonb_object_agg(v.evento_codigo,v.versao),'{}'::jsonb)
      from (select d.evento_codigo,max(d.versao) as versao
        from mensageria_interna.whatsapp_editor_publicacoes p
        join mensageria_interna.whatsapp_editor_rascunhos d on d.id=p.rascunho_id
        where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade) group by d.evento_codigo) v),
    'envio_comercial_ativo',exists(select 1 from mensageria_interna.whatsapp_comercial_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.ativo and c.cliente_teste is null)
   );

 elsif p_acao='historico_rascunhos' then
   ev:=p_dados->>'evento_codigo';
   if p_dados ? 'antes_da_versao' and
      (jsonb_typeof(p_dados->'antes_da_versao') is distinct from 'number'
       or coalesce(p_dados->>'antes_da_versao','') !~ '^[1-9][0-9]{0,8}$') then
     raise exception using errcode='22023',message='VERSAO_INVALIDA';
   end if;
   v_antes:=(p_dados->>'antes_da_versao')::integer;
   return (select coalesce(jsonb_agg(to_jsonb(v) order by v.versao desc),'[]'::jsonb) from (
     select d.evento_codigo,d.nome,d.texto,d.versao,d.criado_em
     from mensageria_interna.whatsapp_editor_rascunhos d
     where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade) and d.evento_codigo=ev
       and (v_antes is null or d.versao<v_antes)
     order by d.versao desc limit 50
   ) v);
 elsif p_acao='publicar_internamente' then
   ev:=p_dados->>'evento_codigo';
   if jsonb_typeof(p_dados->'versao_esperada') is distinct from 'number'
      or coalesce(p_dados->>'versao_esperada','') !~ '^[1-9][0-9]{0,8}$' then
     raise exception using errcode='22023',message='VERSAO_INVALIDA';
   end if;
   esperado:=(p_dados->>'versao_esperada')::integer;
   select e.contexto into v_contexto from public.mensageria_eventos_catalogo e where e.codigo=ev;
   if not found then raise exception using errcode='22023',message='EVENTO_INVALIDO'; end if;
   perform pg_advisory_xact_lock(hashtextextended('whatsapp:editor:'||p_empresa||':'||p_unidade||':'||ev,0));
   select d.* into novo from mensageria_interna.whatsapp_editor_rascunhos d
   where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade) and d.evento_codigo=ev
   order by d.versao desc limit 1;
   if novo.versao is distinct from esperado then
     raise exception using errcode='40001',message='RECARREGUE_O_RASCUNHO';
   end if;
   if btrim(novo.texto)='' or regexp_replace(novo.texto,'[{][{][^{}]*[}][}]','', 'g') ~ '[{][{]|[}][}]'
      or exists (
        select 1 from regexp_matches(novo.texto,'[{][{]([^{}]*)[}][}]','g') as marcador
        where not exists(select 1 from public.mensageria_variaveis_catalogo t
          where t.codigo=btrim(marcador[1]) and v_contexto=any(t.contextos))
      ) then
     raise exception using errcode='22023',message='TEXTO_OU_TAGS_INVALIDAS';
   end if;
   insert into mensageria_interna.whatsapp_editor_publicacoes(rascunho_id,operador_id)
   values(novo.id,auth.uid()) on conflict (rascunho_id) do nothing;
   return jsonb_build_object('estado','publicacao_interna','versao',novo.versao);
 elsif p_acao='salvar_rascunho' then
   if p_dados is null or jsonb_typeof(p_dados)<>'object' or pg_column_size(p_dados)>24000 then
     raise exception using errcode='22023',message='DADOS_INVALIDOS';
   end if;
   ev:=p_dados->>'evento_codigo'; nome:=btrim(p_dados->>'nome'); texto:=p_dados->>'texto';
   if jsonb_typeof(p_dados->'versao_esperada') is distinct from 'number' or coalesce(p_dados->>'versao_esperada','') !~ '^[0-9]{1,9}$' then
     raise exception using errcode='22023',message='VERSAO_OBRIGATORIA';
   end if;
   esperado:=(p_dados->>'versao_esperada')::integer;
   if ev is null or not exists(select 1 from public.mensageria_eventos_catalogo e where e.codigo=ev)
      or nome is null or length(nome) not between 1 and 120 or texto is null or length(texto)>4096 then
     raise exception using errcode='22023',message='MODELO_INVALIDO';
   end if;
   perform pg_advisory_xact_lock(hashtextextended('whatsapp:editor:'||p_empresa||':'||p_unidade||':'||ev,0));
   select coalesce(max(r.versao),0) into atual from mensageria_interna.whatsapp_editor_rascunhos r
     where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,ev);
   if atual<>esperado then raise exception using errcode='40001',message='RECARREGUE_O_RASCUNHO'; end if;
   insert into mensageria_interna.whatsapp_editor_rascunhos(empresa_id,unidade_id,evento_codigo,nome,versao,texto,operador_id)
     values(p_empresa,p_unidade,ev,nome,atual+1,texto,auth.uid()) returning * into novo;
   return jsonb_build_object('id',novo.id,'evento_codigo',ev,'nome',nome,'texto',texto,'versao',novo.versao,'criado_em',novo.criado_em,'estado','rascunho','publicado',false);
 else
   raise exception using errcode='22023',message='ACAO_INVALIDA_OU_PUBLICACAO_BLOQUEADA';
 end if;
end
$function$;
commit;
