-- Backend homologado; nenhuma regra nova, cadastro ou envio ativado.
set local lock_timeout='2s';
do $guard$ begin
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_admin_automacoes(uuid,uuid,text,jsonb)'))) is distinct from 'e1e7a67a0b1f73776503c95c62e7214e' then raise exception 'Divergencia whatsapp_admin_automacoes';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text)'))) is distinct from '1ac0a8f6192ec5954be834ddf5699422' then raise exception 'Divergencia whatsapp_ativar_modelo_verificado';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_capturar_uso_credito()'))) is distinct from '7753c18827fb7e75a6e3e95761d16fc1' then raise exception 'Divergencia whatsapp_capturar_uso_credito';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text)'))) is distinct from '50e3b5db0ea04fc4083ff7e9a44ab560' then raise exception 'Divergencia whatsapp_modelos_meta_gravar';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_modelos_meta_leitura(uuid,uuid,text,jsonb)'))) is distinct from '3b51948b5ead2242081cf38cec6333f8' then raise exception 'Divergencia whatsapp_modelos_meta_leitura';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_outbox_piloto_disponivel(uuid,uuid)'))) is distinct from '5ab246c924114e4d08c88dee248c1f86' then raise exception 'Divergencia whatsapp_outbox_piloto_disponivel';end if;
if md5(pg_get_functiondef(to_regprocedure('mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text)'))) is distinct from '4c5e98b9d4a91ae29e88a35921e7a145' then raise exception 'Divergencia whatsapp_outbox_transicao';end if;
if to_regprocedure('mensageria_interna.whatsapp_registrar_ultimo_banho_validado(uuid,uuid,uuid,uuid,uuid,timestamp with time zone)') is not null then raise exception 'Funcao nova ja existe: whatsapp_registrar_ultimo_banho_validado';end if;
if to_regprocedure('mensageria_interna.whatsapp_capturar_ultimo_banho()') is not null then raise exception 'Funcao nova ja existe: whatsapp_capturar_ultimo_banho';end if;
if to_regprocedure('mensageria_interna.whatsapp_capturar_ciclo_pacote()') is not null then raise exception 'Funcao nova ja existe: whatsapp_capturar_ciclo_pacote';end if;
if exists(select 1 from mensageria_interna.whatsapp_regras_evento where evento_codigo in ('PACOTE_ATIVADO','PACOTE_RENOVADO','ULTIMO_BANHO_PACOTE')) then raise exception 'Novas regras ja existem; interromper';end if;
if not exists(select 1 from pg_trigger where tgrelid='public.contrato_credito_eventos'::regclass and tgname='whatsapp_captura_credito_consumido' and tgenabled='O') then raise exception 'Gatilho resumo ausente';end if;
end $guard$;
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa uuid, p_unidade uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join public.mensageria_destinatarios d on d.cliente_id=c.cliente_teste
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade)
 and c.modo='piloto' and c.expira_em>clock_timestamp()
 and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,clock_timestamp()))
 or exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join mensageria_interna.whatsapp_comercial_config cfg using(empresa_id,unidade_id)
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade)
 and c.modo='comercial' and c.inicio_em<=clock_timestamp()
 and cfg.ativo and cfg.inicio_operacao<=clock_timestamp() and cfg.cliente_teste is null)
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_registrar_ultimo_banho_validado(p_empresa uuid, p_unidade uuid, p_ciclo uuid, p_servico uuid, p_atendimento uuid, p_ocorrido timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare contexto jsonb; registrado uuid;
begin
 if not exists(select 1 from mensageria_interna.whatsapp_regras_evento r
   where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE')
   and r.servico_banho_id=p_servico and r.validada_em is not null
   and r.lote_ativo_desde is not null and r.validada_em<=r.lote_ativo_desde
   and p_ocorrido>=r.lote_ativo_desde) then return false; end if;
 contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo,p_servico,p_atendimento);
 if contexto is null or coalesce((contexto->>'TOTAL_BANHOS_PACOTE')::integer,0)<=0
   or (contexto->>'BANHOS_UTILIZADOS')::integer is distinct from (contexto->>'TOTAL_BANHOS_PACOTE')::integer
   or (contexto->>'BANHOS_RESTANTES')::integer is distinct from 0
   or nullif(btrim(contexto->>'NOME_TUTOR'),'') is null
   or nullif(btrim(contexto->>'NOME_PET'),'') is null
   or nullif(btrim(contexto->>'NOME_PACOTE'),'') is null then return false; end if;
 contexto:=contexto||jsonb_build_object('NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
   'atendimento_id',p_atendimento,'ciclo_id',p_ciclo);
 registrado:=mensageria_interna.whatsapp_registrar_evento(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE',p_ciclo::text,p_ocorrido,contexto);
 return registrado is not null or exists(
   select 1 from mensageria_interna.whatsapp_outbox_eventos e
   where (e.empresa_id,e.unidade_id,e.evento_codigo,e.ocorrencia)=(p_empresa,p_unidade,'ULTIMO_BANHO_PACOTE',p_ciclo::text)
   and e.invalidado_em is null);
end;
$function$;
revoke all on function mensageria_interna.whatsapp_registrar_ultimo_banho_validado(uuid,uuid,uuid,uuid,uuid,timestamp with time zone) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_ultimo_banho()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record;
begin
 if new.estado_novo is distinct from 'consumido' or new.estado_anterior is not distinct from new.estado_novo
  or new.atendimento_id is null then return null; end if;
 for escopo in
   select distinct u.empresa_id,u.unidade_id,i.servico_id
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join mensageria_interna.whatsapp_regras_evento r using(empresa_id,unidade_id)
   where ci.id=new.ciclo_id and r.evento_codigo='ULTIMO_BANHO_PACOTE' and r.servico_banho_id=i.servico_id
 loop
   perform mensageria_interna.whatsapp_registrar_ultimo_banho_validado(escopo.empresa_id,escopo.unidade_id,
     new.ciclo_id,escopo.servico_id,new.atendimento_id,new.ocorrido_em);
 end loop;
 return null;
exception when others then raise log 'Mensageria falhou na captura de ultimo banho. SQLSTATE %',sqlstate; return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_ultimo_banho() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_uso_credito()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record; contexto jsonb;
begin
 if new.estado_novo is distinct from 'consumido' or new.estado_anterior is not distinct from new.estado_novo
   or new.atendimento_id is null then return null; end if;
 for escopo in
   select distinct u.empresa_id,u.unidade_id,r.servico_banho_id
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join mensageria_interna.whatsapp_regras_evento r using(empresa_id,unidade_id)
   where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE' and r.servico_banho_id=i.servico_id
     and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde
 loop
   contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
   if contexto is null then continue; end if;
   if mensageria_interna.whatsapp_registrar_ultimo_banho_validado(escopo.empresa_id,escopo.unidade_id,
     new.ciclo_id,escopo.servico_banho_id,new.atendimento_id,new.ocorrido_em) then continue; end if;
   -- O modelo de resumo vigente exige DATA_PROXIMO_BANHO. Não inventar data.
   contexto:=contexto||jsonb_build_object(
      'NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
      'DATA_PROXIMO_BANHO',coalesce(nullif(contexto->>'DATA_PROXIMO_BANHO',''),
        case when (contexto->>'TOTAL_BANHOS_PACOTE')::integer=(contexto->>'BANHOS_UTILIZADOS')::integer
          then 'Não há outro banho neste ciclo' else 'A definir' end),
      'atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id);
   perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,'RESUMO_USO_PACOTE',
     new.ocorrencia_id::text||':'||new.contrato_item_id::text,new.ocorrido_em,contexto);
 end loop;
 return null;
exception when others then raise log 'Mensageria falhou na captura de credito. SQLSTATE %',sqlstate; return null;
end;
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_ciclo_pacote()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare v record; escopo record; contexto jsonb; ancora uuid; evento text; instante timestamptz;
begin
  if new.estado is distinct from 'em_andamento'
    or new.situacao_financeira is distinct from 'pago'
    or new.materializacao_estado is distinct from 'materializado' then return null; end if;
  if tg_op='UPDATE' then
    if old.estado='em_andamento' and old.situacao_financeira='pago'
      and old.materializacao_estado='materializado' then return null; end if;
  end if;
  -- Gatilho diferido: revalida o estado final da linha, não apenas NEW.
  select ci.id,ci.numero,ci.data_ancora_pretendida,ci.situacao_financeira,
    k.id contrato_id,k.cliente_id,k.pet_id,k.pet_nome_snapshot,k.pacote_nome_snapshot,
    k.valor_pacote_calculado_snapshot,k.valor_contratado,c.nome tutor
    into v
  from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
  join public.clientes c on c.id=k.cliente_id
  where ci.id=new.id and ci.estado='em_andamento' and ci.situacao_financeira='pago'
    and ci.materializacao_estado='materializado' and k.status='ativo';
  if not found or nullif(btrim(v.tutor),'') is null then return null; end if;
  evento:=case when v.numero=1 then 'PACOTE_ATIVADO' when v.numero>1 then 'PACOTE_RENOVADO' end;
  if evento is null then return null; end if;
  select a.id into ancora
  from public.contrato_ciclo_ocorrencias oc
  join public.atendimentos a on a.id=oc.atendimento_id
  join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
  where oc.ciclo_id=v.id and g.cliente_id=v.cliente_id and a.pet_id=v.pet_id
    and oc.estado='materializada' and a.status not in ('cancelado','faltou')
  order by a.inicio_planejado,a.id limit 1;
  if ancora is null then return null; end if;
  instante:=statement_timestamp();
  for escopo in
    select distinct u.empresa_id,u.unidade_id
    from mensageria_interna.clientes_unidades u
    join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
    where u.cliente_id=v.cliente_id and r.evento_codigo=evento
      and r.validada_em is not null and r.lote_ativo_desde is not null
      and r.validada_em<=r.lote_ativo_desde and instante>=r.lote_ativo_desde
  loop
    contexto:=mensageria_interna.whatsapp_contexto_ciclo_pacote(escopo.empresa_id,escopo.unidade_id,v.id);
    if contexto is null then continue; end if;
    perform mensageria_interna.whatsapp_registrar_evento(
      escopo.empresa_id,escopo.unidade_id,evento,v.id::text,instante,
      jsonb_build_object('NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(v.tutor),
        'NOME_PET',v.pet_nome_snapshot,'NOME_PACOTE',v.pacote_nome_snapshot,
        'STATUS_PAGAMENTO','pago','DATA_INICIO_CICLO',v.data_ancora_pretendida,
        'VALOR_PACOTE',v.valor_pacote_calculado_snapshot,'VALOR_CONTRATO',v.valor_contratado,
        'atendimento_id',ancora,'contrato_id',v.contrato_id,'ciclo_id',v.id,
        'contexto_ciclo',contexto));
  end loop;
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de ciclo. SQLSTATE %',sqlstate;
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_ciclo_pacote() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_admin_automacoes(p_empresa uuid, p_unidade uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
declare
  evento text:=p_dados->>'evento';
  versao uuid;
  texto text;
  contexto text;
  corpo text;
  ordem text[];
  modelo text:=p_dados->>'meta_nome';
  idioma text:=p_dados->>'meta_idioma';
  identificador text:=p_dados->>'meta_template_id';
  cliente text:=p_dados->>'cliente';
  r mensageria_interna.whatsapp_regras_evento;
  q text:=left(btrim(coalesce(p_dados->>'busca','')),100);
begin
  if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_acao='consultar' then
    return jsonb_build_object(
      'envio_habilitado',false,
      'regras',(select coalesce(jsonb_agg(to_jsonb(x) order by x.evento_codigo),'[]'::jsonb)
        from (select re.evento_codigo,re.lote_ativo_desde is not null as ativo,re.validada_em,re.meta_template_id,
          re.meta_nome,re.meta_idioma,re.meta_corpo,re.tags_parametros,re.modo_confirmacao,re.antecedencia_minutos,
          re.hora_local,re.janela_inicio,re.janela_fim,re.servico_banho_id
          from mensageria_interna.whatsapp_regras_evento re where (re.empresa_id,re.unidade_id)=(p_empresa,p_unidade)) x),
      'modelos_publicados',(select coalesce(jsonb_agg(to_jsonb(m) order by m.evento_codigo),'[]'::jsonb) from (
        select distinct on (d.evento_codigo) d.evento_codigo,d.versao,d.texto
        from mensageria_interna.whatsapp_editor_rascunhos d
        join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
        where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade)
        order by d.evento_codigo,d.versao desc
      ) m),
      'servicos',(select coalesce(jsonb_agg(to_jsonb(s) order by s.nome),'[]'::jsonb) from (
        select id,nome from public.servicos where ativo order by nome,id limit 200
      ) s)
    );
  elsif p_acao='clientes' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.nome,x.id),'[]'::jsonb) from (
      select c.id,c.nome,right(n.e164,4) as final,
        case when n.e164 is null then 'telefone_invalido'
          when exists(select 1 from public.mensageria_destinatarios dx
            where dx.telefone=n.e164 and dx.cliente_id<>c.id
              and (dx.ativo or not coalesce(d.ativo and d.consentimento,false))) then 'telefone_coincidente'
          when d.id is null then 'sem_autorizacao'
          when not d.consentimento or not d.ativo or a.permitido is false then 'revogado'
          when d.telefone is distinct from n.e164 then 'telefone_alterado'
          when a.destinatario_id is distinct from d.id
            or a.telefone_hash is distinct from encode(sha256(convert_to(n.e164,'UTF8')),'hex')
            then 'sem_evidencia'
          else 'autorizado' end as estado
      from public.clientes c
      left join mensageria_interna.clientes_unidades u on u.cliente_id=c.id
      left join public.mensageria_destinatarios d on d.cliente_id=c.id
      left join lateral (select s.permitido,s.telefone_hash,s.destinatario_id from mensageria_interna.whatsapp_consentimentos s
        where s.cliente_id=c.id and (s.empresa_id,s.unidade_id)=(p_empresa,p_unidade)
        order by s.registrado_em desc,s.id desc limit 1) a on true
      cross join lateral (select mensageria_interna.whatsapp_normalizar_br(c.whatsapp) as e164) n
      where ((u.empresa_id,u.unidade_id)=(p_empresa,p_unidade) or
        (u.cliente_id is null and (select count(*) from mensageria_interna.unidades)=1))
        and (q='' or (length(q)>=2 and strpos(lower(c.nome),lower(q))>0))
      order by c.nome,c.id limit 400
    ) x);
  elsif p_acao='consentimento' then
    -- Usar a trilha e as verificações do worker comercial existente.
    if jsonb_typeof(p_dados->'permitido') is distinct from 'boolean' or cliente is null then
      raise exception using errcode='22023',message='CONSENTIMENTO_INVALIDO';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('whatsapp:consentimento:'||p_empresa::text,0));
    if (p_dados->>'permitido')::boolean and exists (
      select 1 from public.clientes c join public.mensageria_destinatarios d
        on d.telefone=mensageria_interna.whatsapp_normalizar_br(c.whatsapp)
      where c.id=cliente and d.cliente_id<>c.id
    ) then raise exception using errcode='22023',message='TELEFONE_COINCIDENTE'; end if;
    return mensageria_interna.whatsapp_registrar_consentimento(p_empresa,p_unidade,cliente,
      (p_dados->>'permitido')::boolean,p_dados->>'origem',p_dados->>'referencia',(p_dados->>'obtido_em')::timestamptz);
  elsif p_acao='salvar' then
    if evento is null or evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','CONFIRMACAO_AGENDAMENTO',
      'RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
      raise exception using errcode='22023',message='EVENTO_INDISPONIVEL';
    end if;
    if coalesce(modelo,'') !~ '^[a-z0-9_]{1,128}$' or coalesce(idioma,'') !~ '^[a-z]{2}(_[A-Z]{2})?$'
      or identificador is not null and identificador !~ '^[0-9]{5,32}$' then
      raise exception using errcode='22023',message='MODELO_META_INVALIDO';
    end if;
    if (p_dados->>'janela_inicio')::time is null or (p_dados->>'janela_fim')::time is null or
      (p_dados->>'janela_inicio')::time >= (p_dados->>'janela_fim')::time or
      evento in ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE') and not exists(
        select 1 from public.servicos s where s.id=(p_dados->>'servico_banho_id')::uuid and s.ativo
      ) then raise exception using errcode='22023',message='REGRA_INVALIDA'; end if;
    select d.id,btrim(d.texto),e.contexto into versao,texto,contexto
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    join public.mensageria_eventos_catalogo e on e.codigo=d.evento_codigo
    where (d.empresa_id,d.unidade_id,d.evento_codigo)=(p_empresa,p_unidade,evento)
      and d.versao::text=p_dados->>'versao';
    if versao is null then raise exception using errcode='22023',message='VERSAO_PUBLICADA_OBRIGATORIA'; end if;
    select coalesce(array_agg(btrim(m[1]) order by n),'{}') into ordem
    from regexp_matches(texto,'[{][{]([^{}]*)[}][}]','g') with ordinality as partes(m,n);
    if cardinality(ordem)>20 or exists (
      select 1 from unnest(ordem) as tag(codigo) where not exists(
        select 1 from public.mensageria_variaveis_catalogo v where v.codigo=tag.codigo and contexto=any(v.contextos)
      )
    ) then raise exception using errcode='22023',message='TAG_INCOMPATIVEL'; end if;
    corpo:=texto;
    for n in 1..cardinality(ordem) loop
      corpo:=regexp_replace(corpo,'[{][{][^{}]*[}][}]','[KAZA-PARAMETRO-'||n||']');
    end loop;
    if corpo ~ '[{][{]|[}][}]' then raise exception using errcode='22023',message='CORPO_INVALIDO'; end if;
    if texto ~ '[[]KAZA-PARAMETRO-' then raise exception using errcode='22023',message='CORPO_INVALIDO'; end if;
    corpo:=regexp_replace(corpo,'[[]KAZA-PARAMETRO-([0-9]+)[]]','{{\1}}','g');
    if char_length(corpo) not between 1 and 1024 then raise exception using errcode='22023',message='CORPO_INVALIDO'; end if;
    insert into mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo,
      modelo_rascunho_id,meta_template_id,meta_nome,meta_idioma,meta_corpo,tags_parametros,
      modo_confirmacao,antecedencia_minutos,hora_local,janela_inicio,janela_fim,servico_banho_id)
    values(p_empresa,p_unidade,evento,versao,identificador,modelo,idioma,corpo,ordem,
      p_dados->>'modo_confirmacao',(p_dados->>'antecedencia_minutos')::integer,(p_dados->>'hora_local')::time,
      (p_dados->>'janela_inicio')::time,(p_dados->>'janela_fim')::time,(p_dados->>'servico_banho_id')::uuid)
    on conflict (empresa_id,unidade_id,evento_codigo) do update set
      modelo_rascunho_id=excluded.modelo_rascunho_id,meta_template_id=excluded.meta_template_id,
      meta_nome=excluded.meta_nome,meta_idioma=excluded.meta_idioma,meta_corpo=excluded.meta_corpo,
      tags_parametros=excluded.tags_parametros,modo_confirmacao=excluded.modo_confirmacao,
      antecedencia_minutos=excluded.antecedencia_minutos,hora_local=excluded.hora_local,
      janela_inicio=excluded.janela_inicio,janela_fim=excluded.janela_fim,servico_banho_id=excluded.servico_banho_id,
      lote_ativo_desde=null,validada_em=null
    where whatsapp_regras_evento.lote_ativo_desde is null returning * into r;
    if not found then raise exception using errcode='22023',message='DESATIVE_ANTES_DE_EDITAR'; end if;
    return jsonb_build_object('corpo',r.meta_corpo,'tags',r.tags_parametros,'ativo',false);
  elsif p_acao='desativar' then
    update mensageria_interna.whatsapp_regras_evento re set lote_ativo_desde=null,validada_em=null
    where (re.empresa_id,re.unidade_id,re.evento_codigo)=(p_empresa,p_unidade,evento);
    return jsonb_build_object('ativo',false);
  end if;
  raise exception using errcode='22023',message='ACAO_INDISPONIVEL';
end;
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_ativar_modelo_verificado(p_empresa uuid, p_unidade uuid, p_rascunho uuid, p_evento text, p_meta_id text, p_meta_nome text, p_meta_corpo text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
AS $function$
declare instante timestamptz:=clock_timestamp();
begin
  if not mensageria_interna.whatsapp_outbox_piloto_disponivel(p_empresa,p_unidade) and not exists(select 1 from mensageria_interna.whatsapp_outbox_config c where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and c.modo='comercial') then return false;end if;
  if p_evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
    return false;
  end if;
  update mensageria_interna.whatsapp_regras_evento r set
    validada_em=instante,lote_ativo_desde=instante
  where (r.empresa_id,r.unidade_id,r.evento_codigo,r.modelo_rascunho_id)=(p_empresa,p_unidade,p_evento,p_rascunho)
    and r.meta_template_id=p_meta_id and r.meta_nome=p_meta_nome and r.meta_idioma='pt_BR' and r.meta_corpo=p_meta_corpo
    and r.lote_ativo_desde is null and r.janela_inicio<r.janela_fim
    and (p_evento not in ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE') or exists (
      select 1 from public.servicos s where s.id=r.servico_banho_id and s.ativo
    ));
  return found;
end;
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_modelos_meta_gravar(p_empresa uuid, p_unidade uuid, p_waba text, p_acao text, p_rascunho uuid, p_submissao uuid, p_meta_id text, p_estado text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '5s'
AS $function$
declare s mensageria_interna.whatsapp_modelos_meta_submissoes; anterior text;
begin
  if p_acao='reservar' then
    insert into mensageria_interna.whatsapp_modelos_meta_submissoes(empresa_id,unidade_id,rascunho_id,waba,nome)
    select d.empresa_id,d.unidade_id,d.id,p_waba,'kaza_editor_'||replace(d.id::text,'-','')
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    where (d.empresa_id,d.unidade_id,d.id)=(p_empresa,p_unidade,p_rascunho)
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
    on conflict (empresa_id,unidade_id,rascunho_id) do nothing returning * into s;
    if found then
      insert into mensageria_interna.whatsapp_modelos_meta_estados(submissao_id,estado) values(s.id,'RESERVADO');
      return jsonb_build_object('id',s.id,'nome',s.nome,'reservada',true);
    end if;
    select * into s from mensageria_interna.whatsapp_modelos_meta_submissoes x
    where (x.empresa_id,x.unidade_id,x.rascunho_id,x.waba)=(p_empresa,p_unidade,p_rascunho,p_waba);
    if found then return jsonb_build_object('id',s.id,'nome',s.nome,'reservada',false); end if;
    return null;
  elsif p_acao in ('consultar','observar') then
    select * into s from mensageria_interna.whatsapp_modelos_meta_submissoes x
    where (x.empresa_id,x.unidade_id,x.id,x.waba)=(p_empresa,p_unidade,p_submissao,p_waba) for update;
    if not found then return null; end if;
    if p_acao='consultar' then
      return jsonb_build_object('id',s.id,'nome',s.nome,'meta_id',s.meta_id,'rascunho_id',s.rascunho_id);
    end if;
    if s.meta_id is not null and p_meta_id is distinct from s.meta_id then return null; end if;
    if p_meta_id is not null and s.meta_id is null then
      update mensageria_interna.whatsapp_modelos_meta_submissoes x set meta_id=p_meta_id where x.id=s.id;
    end if;
    select x.estado into anterior from mensageria_interna.whatsapp_modelos_meta_estados x
    where x.submissao_id=s.id order by x.id desc limit 1;
    if anterior is distinct from p_estado then
      insert into mensageria_interna.whatsapp_modelos_meta_estados(submissao_id,estado) values(s.id,p_estado);
    end if;
    return jsonb_build_object('id',s.id,'meta_id',coalesce(s.meta_id,p_meta_id),'estado',p_estado);
  end if;
  raise exception using errcode='22023',message='ACAO_INDISPONIVEL';
end;
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_modelos_meta_leitura(p_empresa uuid, p_unidade uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '5s'
AS $function$
declare r jsonb;
begin
  if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_acao='modelo' then
    select jsonb_build_object('id',d.id,'evento',d.evento_codigo,'versao',d.versao,'texto',d.texto,
      'exemplos',coalesce((select jsonb_object_agg(v.codigo,case when d.evento_codigo='COMPROVANTE_AGENDAMENTO_TAXIDOG' and v.codigo='HORARIO_AGENDAMENTO' then 'entre 09h e 09h30 (busca)' else v.exemplo end) from public.mensageria_variaveis_catalogo v
        where e.contexto=any(v.contextos) and length(btrim(v.exemplo)) between 1 and 250),'{}'::jsonb))
      into r
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    join public.mensageria_eventos_catalogo e on e.codigo=d.evento_codigo
    where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade)
      and d.evento_codigo=p_dados->>'evento' and d.versao::text=p_dados->>'versao'
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO');
    return r;
  elsif p_acao='historico' then
    return (select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc,x.id),'[]'::jsonb) from (
      select s.id,s.nome,s.meta_id,s.criado_em,d.evento_codigo,d.versao,
        (select coalesce(jsonb_agg(to_jsonb(h) order by h.id desc),'[]'::jsonb) from (
          select a.id,a.estado,a.observado_em from mensageria_interna.whatsapp_modelos_meta_estados a
          where a.submissao_id=s.id order by a.id desc limit 50
        ) h) as estados
      from mensageria_interna.whatsapp_modelos_meta_submissoes s
      join mensageria_interna.whatsapp_editor_rascunhos d on d.id=s.rascunho_id
      where (s.empresa_id,s.unidade_id)=(p_empresa,p_unidade)
      order by s.criado_em desc,s.id limit 50
    ) x);
  end if;
  raise exception using errcode='22023',message='ACAO_INDISPONIVEL';
end;
$function$;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_outbox_transicao(p_empresa uuid, p_unidade uuid, p_waba text, p_phone text, p_acao text, p_reserva uuid, p_wamid text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '2s'
 SET statement_timeout TO '8s'
AS $function$
declare
  e mensageria_interna.whatsapp_outbox_eventos;
  r mensageria_interna.whatsapp_regras_evento;
  t mensageria_interna.whatsapp_outbox_tentativas;
  agora timestamptz:=clock_timestamp();
  instante_local time:=(agora at time zone 'America/Sao_Paulo')::time;
  estado_novo text; registros integer:=0; destino text; dados jsonb; s record;
begin
  if p_waba is null or p_waba !~ '^[0-9]{5,32}$' or p_phone is null or p_phone !~ '^[0-9]{5,32}$' then
    raise exception using errcode='22023',message='CONTA_META_INVALIDA';
  end if;
  if p_acao='recuperar' then
    for e in
      select q.* from mensageria_interna.whatsapp_outbox_eventos q
      where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.estado in ('reservada','despachando')
        and q.reserva_ate<=agora order by q.reserva_ate,q.id for update skip locked limit 50
    loop
      estado_novo:=case when e.estado='despachando' then 'incerta' when e.tentativas<3 then 'pendente' else 'falhou' end;
      update mensageria_interna.whatsapp_outbox_tentativas a set
        estado=case when e.estado='despachando' then 'incerta' else 'interrompida' end,atualizada_em=agora
      where a.reserva=e.reserva;
      update mensageria_interna.whatsapp_outbox_eventos q
      set estado=estado_novo,reserva_ate=null,reserva=case when estado_novo='incerta' then e.reserva end
      where q.id=e.id;
      registros:=registros+1;
    end loop;
    return to_jsonb(registros);
  elsif p_acao='reconciliar' then
    for e in
      select q.* from mensageria_interna.whatsapp_outbox_eventos q
      join mensageria_interna.whatsapp_outbox_tentativas a on a.reserva=q.reserva
      where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and (a.waba,a.phone)=(p_waba,p_phone)
        and q.estado in ('incerta','aceita','entregue') and a.despachada_em>=agora-interval '7 days'
      order by a.atualizada_em,a.reserva for update of q skip locked limit 25
    loop
      select * into t from mensageria_interna.whatsapp_outbox_tentativas a where a.reserva=e.reserva;
      select min(i.mensagem_externa_id) as wamid, max(case i.status_meta
          when 'read' then 4 when 'delivered' then 3 when 'failed' then 2 when 'sent' then 1 end) as nivel
        into s
      from public.mensageria_webhook_itens_meta i
      join public.mensageria_webhooks_meta w on w.id=i.webhook_id and w.assinatura_validada_at is not null
      cross join lateral jsonb_path_query(w.payload,'$.entry[*]') entrada
      cross join lateral jsonb_path_query(entrada,'$.changes[*].value') v
      cross join lateral jsonb_path_query(v,'$.statuses[*]') st
      where i.tipo='status' and i.ocorrido_at>=t.despachada_em-interval '1 minute'
        and length(i.mensagem_externa_id) between 10 and 506 and i.mensagem_externa_id ~ '^wamid[.][!-~]+$'
        and entrada->>'id'=p_waba and v->'metadata'->>'phone_number_id'=p_phone
        and st->>'id'=i.mensagem_externa_id and st->>'status'=i.status_meta
        and st->>'biz_opaque_callback_data'='kaza-evento:'||t.reserva::text
        and t.recebedor_hash=sha256(convert_to(st->>'recipient_id','UTF8'))
        and (t.wamid is null or t.wamid=i.mensagem_externa_id)
      having count(distinct i.mensagem_externa_id)=1;
      if s.nivel is not null then
        estado_novo:=case s.nivel when 4 then 'lida' when 3 then 'entregue'
          when 2 then 'falhou' else 'aceita' end;
        if e.estado<>'entregue' or estado_novo='lida' then
          if e.estado<>estado_novo then
            update mensageria_interna.whatsapp_outbox_tentativas a
              set estado=estado_novo,wamid=s.wamid,atualizada_em=agora where a.reserva=e.reserva;
            update mensageria_interna.whatsapp_outbox_eventos q set estado=estado_novo where q.id=e.id;
            registros:=registros+1;
          end if;
        end if;
      end if;
      update mensageria_interna.whatsapp_outbox_tentativas a set atualizada_em=agora where a.reserva=e.reserva;
    end loop;
    return to_jsonb(registros);
  elsif p_acao='reservar' then
    select q.* into e
    from mensageria_interna.whatsapp_outbox_eventos q
    join mensageria_interna.whatsapp_regras_evento re using (empresa_id,unidade_id,evento_codigo)
    where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.estado='pendente'
      and q.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
      and q.invalidado_em is null and q.disponivel_em<=agora and q.tentativas<3
      and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,q.snapshot,q.ocorrido_em)
      and q.ocorrido_em>=re.lote_ativo_desde and re.validada_em<=re.lote_ativo_desde
      and re.meta_template_id is not null and re.modelo_rascunho_id is not null
      and instante_local>=re.janela_inicio and instante_local<re.janela_fim
      and q.registrado_em>=agora-interval '24 hours'
    order by q.disponivel_em,q.id for update of q skip locked limit 1;
    if not found then return null; end if;
    update mensageria_interna.whatsapp_outbox_eventos q set estado='reservada',
      reserva=gen_random_uuid(),reserva_ate=agora+interval '2 minutes',tentativas=q.tentativas+1
    where q.id=e.id returning * into e;
    insert into mensageria_interna.whatsapp_outbox_tentativas(reserva,evento_id,numero,estado,waba,phone)
    values(e.reserva,e.id,e.tentativas,'reservada',p_waba,p_phone);
    return jsonb_build_object('reserva',e.reserva);
  end if;

  select q.* into e from mensageria_interna.whatsapp_outbox_eventos q
  join mensageria_interna.whatsapp_outbox_tentativas a on a.reserva=q.reserva
  where (q.empresa_id,q.unidade_id)=(p_empresa,p_unidade) and q.reserva=p_reserva and (a.waba,a.phone)=(p_waba,p_phone)
  for update of q;
  if not found then return null; end if;
  if p_acao in ('preparar','autorizar') and e.estado='reservada' and e.reserva_ate>agora then
    select re.* into r from mensageria_interna.whatsapp_regras_evento re
    where (re.empresa_id,re.unidade_id,re.evento_codigo)=(p_empresa,p_unidade,e.evento_codigo);
    if mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,e.snapshot,e.ocorrido_em) and e.invalidado_em is null and e.ocorrido_em>=r.lote_ativo_desde and r.validada_em<=r.lote_ativo_desde
      and instante_local>=r.janela_inicio and instante_local<r.janela_fim
      and e.registrado_em>=agora-interval '24 hours' and r.meta_template_id is not null
      and r.modelo_rascunho_id is not null then
      select d.telefone,e.snapshot||jsonb_build_object('NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(c.nome),'NOME_PET',coalesce(a.pet_nome_snapshot,p.nome),
        'NOME_EMPRESA',emp.nome)
      into destino,dados
      from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
      join public.clientes c on c.id=g.cliente_id
      join public.pets p on p.id=a.pet_id and p.cliente_id=c.id
      join mensageria_interna.empresas emp on emp.id=p_empresa
      join public.mensageria_destinatarios d on d.cliente_id=c.id
      where a.id::text=e.snapshot->>'atendimento_id'
        and (e.evento_codigo in ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE') and a.status='concluido'
          and exists(select 1 from public.contrato_creditos_contexto_044 x
            where x.atendimento_atual_id=a.id and x.ciclo_id::text=e.snapshot->>'ciclo_id'
              and x.servico_id=r.servico_banho_id and x.estado_comercial='consumido')
          and (e.evento_codigo<>'ULTIMO_BANHO_PACOTE' or not exists (
            select 1 from public.contrato_creditos_contexto_044 x
            where x.ciclo_id::text=e.snapshot->>'ciclo_id' and x.servico_id=r.servico_banho_id
              and x.estado_comercial is distinct from 'consumido'))
          or e.evento_codigo in ('PACOTE_ATIVADO','PACOTE_RENOVADO') and exists(
            select 1 from public.contrato_ciclos ci
            join public.contratos k on k.id=ci.contrato_id
            join public.contrato_ciclo_ocorrencias oc on oc.ciclo_id=ci.id
            where ci.id::text=e.snapshot->>'ciclo_id' and k.id::text=e.snapshot->>'contrato_id'
              and k.status='ativo' and ci.estado='em_andamento' and ci.situacao_financeira='pago'
              and ci.materializacao_estado='materializado' and oc.atendimento_id=a.id and oc.estado='materializada'
              and k.cliente_id=g.cliente_id and k.pet_id=a.pet_id
              and ((e.evento_codigo='PACOTE_ATIVADO' and ci.numero=1) or (e.evento_codigo='PACOTE_RENOVADO' and ci.numero>1)))
          or g.id::text=e.snapshot->>'grupo_id' and (
            e.evento_codigo='AGENDAMENTO_CANCELADO' and a.status='cancelado'
            or e.evento_codigo='COMPROVANTE_AGENDAMENTO' and g.modalidade='normal' and a.status in ('agendado','confirmado')
            or e.evento_codigo='COMPROVANTE_AGENDAMENTO_TAXIDOG' and g.modalidade='taxidog' and a.status in ('agendado','confirmado')
            or e.evento_codigo='AGENDAMENTO_REMARCADO' and a.status in ('agendado','confirmado')))
        and d.telefone ~ '^[+]55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$'
        and mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa,p_unidade,d.id,e.ocorrido_em);
    end if;
    if destino is not null then
      -- A autorização verifica o mesmo payload lido antes da consulta à Meta.
      dados:=jsonb_build_object('reserva',e.reserva,'to',substring(destino from 2),'snapshot',dados,
        'id',r.meta_template_id,'nome',r.meta_nome,'idioma',r.meta_idioma,'corpo',r.meta_corpo,'tags',r.tags_parametros);
      if p_acao='autorizar' then
        if p_wamid is distinct from encode(sha256(convert_to(dados::text,'UTF8')),'hex') then return null; end if;
        update mensageria_interna.whatsapp_outbox_eventos q set estado='despachando',reserva_ate=agora+interval '2 minutes'
          where q.id=e.id;
        update mensageria_interna.whatsapp_outbox_tentativas a set estado='despachando',despachada_em=agora,
          recebedor_hash=sha256(convert_to(substring(destino from 2),'UTF8')),atualizada_em=agora where a.reserva=e.reserva;
      end if;
      return dados||jsonb_build_object('prova',encode(sha256(convert_to(dados::text,'UTF8')),'hex'));
    end if;
    estado_novo:='bloqueada';
  elsif p_acao='bloquear' and e.estado='reservada' then
    estado_novo:='bloqueada';
  elsif p_acao='liberar' and e.estado='reservada' then
    estado_novo:=case when e.tentativas<3 then 'pendente' else 'falhou' end;
  elsif e.estado='despachando' and p_acao in ('aceita','incerta','recusada','limitada') then
    estado_novo:=case when p_acao='aceita' and length(p_wamid) between 10 and 506 and p_wamid ~ '^wamid[.][!-~]+$' then 'aceita'
      when p_acao in ('incerta','aceita') then 'incerta'
      when p_acao='limitada' and e.tentativas<3 then 'pendente' else 'falhou' end;
  else
    return null;
  end if;
  update mensageria_interna.whatsapp_outbox_tentativas a set
    estado=case when p_acao='limitada' then 'limitada' when p_acao='liberar' then 'liberada' else estado_novo end,
    wamid=case when estado_novo='aceita' then p_wamid end,atualizada_em=agora where a.reserva=e.reserva;
  update mensageria_interna.whatsapp_outbox_eventos q
    set estado=estado_novo,reserva=case when estado_novo in ('aceita','incerta','falhou') then e.reserva end,
      reserva_ate=null,disponivel_em=case when estado_novo='pendente'
        then agora+make_interval(mins=>e.tentativas*2) else e.disponivel_em end
  where q.id=e.id;
  return null;
end;
$function$;
create constraint trigger whatsapp_captura_ultimo_banho after insert on public.contrato_credito_eventos deferrable initially deferred for each row when (new.estado_novo='consumido' and new.atendimento_id is not null) execute function mensageria_interna.whatsapp_capturar_ultimo_banho();
create constraint trigger whatsapp_capturar_ciclo_pacote_insert after insert on public.contrato_ciclos deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_ciclo_pacote();
create constraint trigger whatsapp_capturar_ciclo_pacote_update after update of estado,situacao_financeira,materializacao_estado on public.contrato_ciclos deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_ciclo_pacote();
