CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_editor_producao(p_empresa uuid, p_unidade uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare ev text; nome text; texto text; atual integer; esperado integer; novo mensageria_interna.whatsapp_editor_rascunhos%rowtype;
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
    'publicacao_habilitada',false,
    'envio_comercial_ativo',exists(select 1 from mensageria_interna.whatsapp_comercial_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.ativo and c.cliente_teste is null)
   );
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
