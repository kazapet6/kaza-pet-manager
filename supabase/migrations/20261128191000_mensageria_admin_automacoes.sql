begin;
set local lock_timeout='2s';

create function mensageria_interna.whatsapp_admin_automacoes(
 p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' set statement_timeout='8s' as $$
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
    if evento is null or evento not in ('COMPROVANTE_AGENDAMENTO','CONFIRMACAO_AGENDAMENTO',
      'RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
      raise exception using errcode='22023',message='EVENTO_INDISPONIVEL';
    end if;
    if coalesce(modelo,'') !~ '^[a-z0-9_]{1,128}$' or coalesce(idioma,'') !~ '^[a-z]{2}(_[A-Z]{2})?$'
      or identificador is not null and identificador !~ '^[0-9]{5,32}$' then
      raise exception using errcode='22023',message='MODELO_META_INVALIDO';
    end if;
    if (p_dados->>'janela_inicio')::time is null or (p_dados->>'janela_fim')::time is null or
      (p_dados->>'janela_inicio')::time >= (p_dados->>'janela_fim')::time or
      evento='RESUMO_USO_PACOTE' and not exists(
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
$$;
revoke all on function mensageria_interna.whatsapp_admin_automacoes(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_admin_automacoes(uuid,uuid,text,jsonb) to authenticated;

create function public.mensageria_admin_automacoes(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb default '{}')
returns jsonb language sql security invoker set search_path='' as $$
 select mensageria_interna.whatsapp_admin_automacoes(p_empresa,p_unidade,p_acao,p_dados)
$$;
revoke all on function public.mensageria_admin_automacoes(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_admin_automacoes(uuid,uuid,text,jsonb) to authenticated;
commit;
