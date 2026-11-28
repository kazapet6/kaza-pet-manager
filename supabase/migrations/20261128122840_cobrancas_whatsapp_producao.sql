begin;

create table mensageria_interna.whatsapp_cobranca_config (
  empresa_id uuid not null,
  unidade_id uuid not null,
  ativo boolean not null default false,
  atraso_dias integer not null default 1 check (atraso_dias between 1 and 90),
  intervalo_dias integer not null default 7 check (intervalo_dias between 1 and 30),
  inicio time not null default '09:00',
  fim time not null default '18:00',
  template text check (template ~ '^[a-z][a-z0-9_]{2,100}$'),
  rascunho text not null default '',
  revisao integer not null default 0,
  versao_id uuid references public.mensageria_modelo_versoes(id),
  primary key (empresa_id,unidade_id),
  check (inicio < fim)
);
alter table mensageria_interna.whatsapp_cobranca_config enable row level security;
revoke all on mensageria_interna.whatsapp_cobranca_config from public,anon,authenticated,service_role;
grant select on mensageria_interna.whatsapp_cobranca_config to service_role;

create function mensageria_interna.whatsapp_administrar(p_empresa uuid,p_unidade uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(auth.jwt()->'app_metadata'->>'role'='internal'
    and auth.jwt()->'app_metadata'->'whatsapp_admin'='true'::jsonb,false)
    and exists(select 1 from mensageria_interna.acessos_unidades
      where usuario_id=auth.uid() and empresa_id=p_empresa and unidade_id=p_unidade)
$$;
revoke all on function mensageria_interna.whatsapp_administrar(uuid,uuid) from public,anon,authenticated,service_role;

create function public.mensageria_saldo_cobranca_producao(p_atendimento uuid)
returns jsonb language plpgsql stable security invoker set search_path = '' as $$
declare a record; pacote jsonb; saldo numeric; ciclo uuid; contrato uuid; referencia date;
begin
  select at.id,at.valor_final,at.status,at.inicio_planejado,g.cliente_id,at.pet_id,
    coalesce(f.isento,false) isento
  into a from public.atendimentos at
  join public.grupos_agendamento g on g.id=at.grupo_agendamento_id
  left join public.atendimento_financeiro f on f.atendimento_id=at.id
  where at.id=p_atendimento and at.status not in ('cancelado','faltou');
  if not found then return null; end if;

  pacote := public.financeiro_pacote_056(p_atendimento);
  if pacote is not null then
    ciclo := (pacote->>'cicloId')::uuid;
    select c.contrato_id,c.data_ancora_pretendida into contrato,referencia
    from public.contrato_ciclos c join public.contratos ct on ct.id=c.contrato_id
    where c.id=ciclo and c.estado in ('reservado','em_andamento')
      and ct.cliente_id=a.cliente_id and ct.pet_id=a.pet_id and ct.status not in ('cancelado','concluido')
      and exists(select 1 from public.contrato_creditos_contexto_044 v
        where v.ciclo_id=ciclo and v.atendimento_atual_id=a.id);
    if not found or pacote->>'situacao' is distinct from 'pendente'
      or pacote->>'recebimento' is not null then return null; end if;
    -- A regra comercial atual aceita somente quitação integral do pacote.
    saldo := (pacote->>'valor')::numeric;
  else
    if a.isento or a.status<>'concluido' then return null; end if;
    saldo := a.valor_final - (select coalesce(sum(valor),0)
      from public.atendimento_recebimentos where atendimento_id=a.id);
  end if;
  if saldo is null or saldo<=0 then return null; end if;
  return jsonb_build_object('saldo',saldo,'ciclo',ciclo,'contrato',contrato,
    'obrigacao',case when ciclo is null then 'atendimento:'||a.id else 'ciclo:'||ciclo end,
    'cliente',a.cliente_id,'pet',a.pet_id,
    'referencia',coalesce(referencia,(a.inicio_planejado at time zone 'America/Sao_Paulo')::date));
end;
$$;

create function public.mensageria_enfileirar_cobranca_producao(
  p_empresa uuid,p_unidade uuid,p_waba text,p_phone text,p_destino text
) returns integer language plpgsql security invoker set search_path = '' set statement_timeout = '8s' as $$
declare cfg mensageria_interna.whatsapp_cobranca_config%rowtype; total integer; hoje date;
begin
  select * into cfg from mensageria_interna.whatsapp_cobranca_config
  where empresa_id=p_empresa and unidade_id=p_unidade and ativo and versao_id is not null and template is not null
    and (clock_timestamp() at time zone 'America/Sao_Paulo')::time >= inicio
    and (clock_timestamp() at time zone 'America/Sao_Paulo')::time < fim;
  with obsoletas as (
    select m.id from public.mensageria_mensagens m
    join public.mensageria_eventos e on e.id=m.evento_id
    left join mensageria_interna.whatsapp_cobranca_config c on c.empresa_id=e.empresa_id and c.unidade_id=e.unidade_id
    cross join lateral (select public.mensageria_saldo_cobranca_producao(e.atendimento_id) dados offset 0) s
    where e.empresa_id=p_empresa and e.unidade_id=p_unidade and m.status='pendente'
      and m.whatsapp_envio->>'kind'='cobranca'
      and (s.dados->>'obrigacao' is distinct from e.contexto->>'obrigacao'
        or c.ativo is distinct from true or m.modelo_versao_id is distinct from c.versao_id)
    order by m.id for update of m skip locked limit 100
  )
  update public.mensageria_mensagens m set status='cancelada',whatsapp_disponivel_em=null,
    cancelamento_motivo='COBRANCA_INELEGIVEL',updated_at=clock_timestamp()
  from obsoletas o where m.id=o.id;
  if cfg.empresa_id is null then return 0; end if;
  hoje := (clock_timestamp() at time zone 'America/Sao_Paulo')::date;
  with candidato as materialized (
    select at.id,d.id destinatario,s.dados,
      greatest((hoje-((s.dados->>'referencia')::date+cfg.atraso_dias))/cfg.intervalo_dias,0) ocorrencia
    from public.mensageria_destinatarios d
    join mensageria_interna.clientes_unidades u on u.cliente_id=d.cliente_id
    join public.grupos_agendamento g on g.cliente_id=d.cliente_id
    join public.atendimentos at on at.grupo_agendamento_id=g.id
    cross join lateral (select public.mensageria_saldo_cobranca_producao(at.id) dados offset 0) s
    where u.empresa_id=p_empresa and u.unidade_id=p_unidade and d.ativo and d.consentimento
      and regexp_replace(d.telefone,'^\+','')=p_destino
      and (s.dados->>'referencia')::date+cfg.atraso_dias<=hoje
      and not exists(select 1 from public.mensageria_preferencias p where p.destinatario_id=d.id
        and p.evento_codigo='CLIENTE_ENTROU_INADIMPLENCIA' and not p.permitido)
    order by at.inicio_planejado,at.id limit 100
  ), escolhido as (
    select distinct on (dados->>'obrigacao') *,
      'wa:cobranca:'||(dados->>'obrigacao')||':'||ocorrencia as chave
    from candidato c
    where not exists(select 1 from public.mensageria_eventos e
      join public.mensageria_mensagens m on m.evento_id=e.id
      where e.empresa_id=p_empresa and e.unidade_id=p_unidade
        and e.evento_codigo='CLIENTE_ENTROU_INADIMPLENCIA' and e.contexto->>'obrigacao'=c.dados->>'obrigacao'
        and (m.status in ('processando','resultado_incerto') or
          (m.status='enviada' and m.updated_at>clock_timestamp()-make_interval(days=>cfg.intervalo_dias))))
    order by dados->>'obrigacao',id
  ), regra as (
    select r.id from public.mensageria_regras r
    where r.evento_codigo='CLIENTE_ENTROU_INADIMPLENCIA' and r.ativo and r.modelo_versao_id=cfg.versao_id
    order by id limit 1
  ), eventos as (
    insert into public.mensageria_eventos(evento_codigo,chave_ocorrencia,cliente_id,pet_id,atendimento_id,
      contrato_id,empresa_id,unidade_id,contexto)
    select 'CLIENTE_ENTROU_INADIMPLENCIA',c.chave,c.dados->>'cliente',c.dados->>'pet',c.id,
      (c.dados->>'contrato')::uuid,p_empresa,p_unidade,jsonb_build_object('ciclo',c.dados->>'ciclo','obrigacao',c.dados->>'obrigacao','ocorrencia',c.ocorrencia)
    from escolhido c cross join regra r
    on conflict do nothing returning id,chave_ocorrencia
  )
  insert into public.mensageria_mensagens(evento_id,regra_id,destinatario_id,modelo_versao_id,chave_comunicacao,
    status,whatsapp_envio,whatsapp_disponivel_em)
  select e.id,r.id,c.destinatario,cfg.versao_id,c.chave,'pendente',
    jsonb_build_object('kind','cobranca','to',p_destino,'waba',p_waba,'phone',p_phone,'template',cfg.template),
    clock_timestamp()
  from eventos e join escolhido c on c.chave=e.chave_ocorrencia cross join regra r on conflict do nothing;
  get diagnostics total = row_count;
  return total;
end;
$$;

create function public.mensageria_revalidar_cobranca_producao(p_empresa uuid,p_unidade uuid,p_reserva uuid)
returns jsonb language plpgsql security invoker set search_path = '' set lock_timeout = '2s' as $$
declare r record; saldo jsonb; vars jsonb; chave text; texto text;
begin
  select m.id,m.whatsapp_envio,e.atendimento_id,e.contexto,c.nome tutor,p.nome pet,emp.nome empresa_nome,v.texto,cfg.template,cfg.atraso_dias,cfg.intervalo_dias
  into r from public.mensageria_mensagens m
  join public.mensageria_tentativas t on t.mensagem_id=m.id and t.whatsapp_reserva=p_reserva and t.status='iniciada'
  join public.mensageria_eventos e on e.id=m.evento_id and e.empresa_id=p_empresa and e.unidade_id=p_unidade
  join mensageria_interna.whatsapp_cobranca_config cfg on cfg.empresa_id=p_empresa and cfg.unidade_id=p_unidade and cfg.ativo
    and cfg.versao_id=m.modelo_versao_id and cfg.template=m.whatsapp_envio->>'template'
  join mensageria_interna.empresas emp on emp.id=p_empresa
  join public.mensageria_modelo_versoes v on v.id=cfg.versao_id and v.estado='publicada'
  join public.mensageria_regras regra on regra.id=m.regra_id and regra.ativo
  join public.clientes c on c.id=e.cliente_id join public.pets p on p.id=e.pet_id and p.cliente_id=c.id
  join mensageria_interna.clientes_unidades u on u.cliente_id=c.id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
  join public.mensageria_destinatarios d on d.id=m.destinatario_id and d.cliente_id=c.id
  where m.status='processando' and m.whatsapp_envio->>'kind'='cobranca' and d.ativo and d.consentimento
    and regexp_replace(d.telefone,'^\+','')=m.whatsapp_envio->>'to'
    and (clock_timestamp() at time zone 'America/Sao_Paulo')::time>=cfg.inicio
    and (clock_timestamp() at time zone 'America/Sao_Paulo')::time<cfg.fim
    and not exists(select 1 from public.mensageria_preferencias pr where pr.destinatario_id=d.id
      and pr.evento_codigo=e.evento_codigo and not pr.permitido);
  if found then
    -- Os recebimentos avulsos serializam no atendimento e os pacotes no ciclo.
    if r.contexto->>'ciclo' is not null then
      perform 1 from public.contrato_ciclos where id=(r.contexto->>'ciclo')::uuid for share;
    else
      perform 1 from public.atendimentos where id=r.atendimento_id for share;
    end if;
    saldo := public.mensageria_saldo_cobranca_producao(r.atendimento_id);
    if saldo is not null and saldo->>'obrigacao'=r.contexto->>'obrigacao'
      and (saldo->>'referencia')::date+r.atraso_dias <= (clock_timestamp() at time zone 'America/Sao_Paulo')::date
      and (((clock_timestamp() at time zone 'America/Sao_Paulo')::date-((saldo->>'referencia')::date+r.atraso_dias))
        / r.intervalo_dias) = (r.contexto->>'ocorrencia')::integer then
      vars := jsonb_build_object('NOME_TUTOR',r.tutor,'NOME_PET',r.pet,'NOME_EMPRESA',r.empresa_nome,
        'VALOR_EM_ABERTO','R$ '||replace(to_char((saldo->>'saldo')::numeric,'FM999999990.00'),'.',','),
        'DATA_REFERENCIA',to_char((saldo->>'referencia')::date,'DD/MM/YYYY'));
      texto := r.texto;
      foreach chave in array array['NOME_TUTOR','NOME_PET','NOME_EMPRESA','VALOR_EM_ABERTO','DATA_REFERENCIA'] loop
        texto := replace(texto,'{{'||chave||'}}',vars->>chave);
      end loop;
      return jsonb_build_object('template',r.template,'texto',texto,'variaveis',vars,'modelo',r.texto);
    end if;
  end if;
  return null;
end;
$$;

revoke all on function public.mensageria_saldo_cobranca_producao(uuid),
  public.mensageria_enfileirar_cobranca_producao(uuid,uuid,text,text,text),
  public.mensageria_revalidar_cobranca_producao(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.mensageria_saldo_cobranca_producao(uuid),
  public.mensageria_enfileirar_cobranca_producao(uuid,uuid,text,text,text),
  public.mensageria_revalidar_cobranca_producao(uuid,uuid,uuid) to service_role;

insert into public.mensageria_variaveis_catalogo(codigo,label,contextos,tipo,exemplo,obrigatoria,tratamento_ausencia,descricao_fonte)
values ('VALOR_EM_ABERTO','Saldo pendente',array['atendimento'],'moeda','R$ 0,00',false,'erro','Saldo apurado pelo backend financeiro'),
  ('DATA_REFERENCIA','Data de referência',array['atendimento'],'data','DD/MM/AAAA',false,'erro','Data do atendimento ou âncora do ciclo')
on conflict(codigo) do nothing;

insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel,descricao)
values('CLIENTE_ENTROU_INADIMPLENCIA','Cobrança de saldo pendente','atendimento','definido',true,'Saldo revalidado no financeiro')
on conflict (codigo) do nothing;

create function public.mensageria_cancelar_cobranca_producao(p_empresa uuid,p_unidade uuid,p_reserva uuid)
returns boolean language plpgsql security invoker set search_path = '' set lock_timeout='2s' as $$
begin
  if not public.mensageria_finalizar_whatsapp_producao(p_empresa,p_unidade,p_reserva,'recusada',null) then return false; end if;
  update public.mensageria_mensagens m set status='cancelada',cancelamento_motivo='COBRANCA_INELEGIVEL'
  from public.mensageria_tentativas t
  where t.whatsapp_reserva=p_reserva and t.mensagem_id=m.id and m.whatsapp_envio->>'kind'='cobranca';
  return found;
end;
$$;
revoke all on function public.mensageria_cancelar_cobranca_producao(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function public.mensageria_cancelar_cobranca_producao(uuid,uuid,uuid) to service_role;

create table mensageria_interna.whatsapp_auditoria_central (
  id bigint generated always as identity primary key,
  empresa_id uuid not null,
  unidade_id uuid not null,
  operador_id uuid not null,
  acao text not null,
  ocorrido_em timestamptz not null default clock_timestamp()
);
alter table mensageria_interna.whatsapp_auditoria_central enable row level security;
revoke all on mensageria_interna.whatsapp_auditoria_central from public,anon,authenticated,service_role;
create index whatsapp_auditoria_central_escopo_idx
  on mensageria_interna.whatsapp_auditoria_central (empresa_id,unidade_id,ocorrido_em desc,id desc);

create function public.mensageria_central_producao(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = '' set lock_timeout='2s' as $$
declare cfg mensageria_interna.whatsapp_cobranca_config%rowtype;
  modelo uuid; codigo_modelo text; v_numero bigint; versao uuid; res jsonb;
begin
  if not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_acao='consultar' then
    select * into cfg from mensageria_interna.whatsapp_cobranca_config where empresa_id=p_empresa and unidade_id=p_unidade;
    select coalesce(jsonb_agg(to_jsonb(i) order by i.criada_em desc,i.id),'[]'::jsonb) into res from (
      select m.id,e.evento_codigo,e.atendimento_id,m.status,m.status_meta,m.created_at criada_em,
        m.cancelamento_motivo,
        (select coalesce(jsonb_agg(to_jsonb(t) order by t.numero),'[]'::jsonb) from (
          select numero,status,detalhe,codigo_externo,iniciado_at,finalizado_at
          from public.mensageria_tentativas where mensagem_id=m.id order by numero desc limit 10
        ) t) tentativas
      from public.mensageria_mensagens m join public.mensageria_eventos e on e.id=m.evento_id
      where e.empresa_id=p_empresa and e.unidade_id=p_unidade
      order by m.created_at desc,m.id limit 50
    ) i;
    return jsonb_build_object('config',to_jsonb(cfg),'historico',res,'auditoria',(
      select coalesce(jsonb_agg(to_jsonb(a) order by a.ocorrido_em desc,a.id desc),'[]'::jsonb)
      from (select id,acao,ocorrido_em,operador_id from mensageria_interna.whatsapp_auditoria_central
        where empresa_id=p_empresa and unidade_id=p_unidade order by ocorrido_em desc,id desc limit 30) a
    ),'lembretes',(
      select to_jsonb(h) from public.mensageria_whatsapp_horarios_producao h
      where h.empresa_id=p_empresa and h.unidade_id=p_unidade
    ));
  end if;
  if p_acao is null or p_acao not in ('salvar_cobranca','publicar_cobranca','configurar_lembrete','reprocessar_status') then
    raise exception using errcode='22023',message='ACAO_INVALIDA';
  end if;
  insert into mensageria_interna.whatsapp_auditoria_central(empresa_id,unidade_id,operador_id,acao)
    values(p_empresa,p_unidade,auth.uid(),p_acao);
  if p_acao='reprocessar_status' then
    select to_jsonb(t) into res from public.mensageria_tentativas t
    join public.mensageria_mensagens m on m.id=t.mensagem_id
    join public.mensageria_eventos e on e.id=m.evento_id
    where m.id=(p_dados->>'mensagem')::uuid and e.empresa_id=p_empresa and e.unidade_id=p_unidade
      and t.status='enviada' and t.meta_waba_id is not null and t.meta_phone_number_id is not null
    order by t.numero desc limit 1;
    if res is null then return jsonb_build_object('estado','nenhum_evento_elegivel'); end if;
    select jsonb_build_object('estado',public.mensageria_consumir_webhook_producao(i.id,
      res->>'meta_waba_id',res->>'meta_phone_number_id',true))
    into res from public.mensageria_webhook_itens_meta i
    where i.mensagem_externa_id=res->>'codigo_externo' and i.tipo='status'
      and i.processamento_status='erro' and i.falha_definitiva and i.erro_codigo='CORRELACAO_PENDENTE'
    order by i.created_at,i.id limit 1;
    return coalesce(res,jsonb_build_object('estado','nenhum_evento_elegivel'));
  end if;
  if p_acao='configurar_lembrete' then
    insert into public.mensageria_whatsapp_horarios_producao(empresa_id,unidade_id,ativo,modo,
      antecedencia_minutos,hora_local,inicio_permitido,fim_permitido)
    values(p_empresa,p_unidade,(p_dados->>'ativo')::boolean,p_dados->>'modo',
      (p_dados->>'antecedencia')::integer,(p_dados->>'hora')::time,
      (p_dados->>'inicio')::time,(p_dados->>'fim')::time)
    on conflict(empresa_id,unidade_id) do update
      set ativo=excluded.ativo,modo=excluded.modo,antecedencia_minutos=excluded.antecedencia_minutos,
        hora_local=excluded.hora_local,inicio_permitido=excluded.inicio_permitido,fim_permitido=excluded.fim_permitido;
    perform public.mensageria_configurar_ocorrencias_producao(p_empresa,p_unidade,array(select jsonb_array_elements_text(p_dados->'modos')));
    return jsonb_build_object('ok',true);
  end if;
  insert into mensageria_interna.whatsapp_cobranca_config(empresa_id,unidade_id)
    values(p_empresa,p_unidade) on conflict do nothing;
  select * into strict cfg from mensageria_interna.whatsapp_cobranca_config
    where empresa_id=p_empresa and unidade_id=p_unidade for update;
  if cfg.revisao is distinct from (p_dados->>'revisao')::integer then
    raise exception using errcode='40001',message='RECARREGUE_A_CONFIGURACAO';
  end if;
  if p_acao='salvar_cobranca' then
    if length(p_dados->>'rascunho')>1024 or
      regexp_replace(p_dados->>'rascunho','\{\{(NOME_TUTOR|NOME_PET|NOME_EMPRESA|VALOR_EM_ABERTO|DATA_REFERENCIA)\}\}','','g') ~ '[{}]' then
      raise exception using errcode='22023',message='MODELO_INVALIDO';
    end if;
    update mensageria_interna.whatsapp_cobranca_config set
      ativo=(p_dados->>'ativo')::boolean and cfg.versao_id is not null and
        cfg.template is not distinct from nullif(p_dados->>'template',''),
      atraso_dias=(p_dados->>'atraso_dias')::integer,intervalo_dias=(p_dados->>'intervalo_dias')::integer,
      inicio=(p_dados->>'inicio')::time,fim=(p_dados->>'fim')::time,
      template=nullif(p_dados->>'template',''),rascunho=p_dados->>'rascunho',revisao=cfg.revisao+1
    where empresa_id=p_empresa and unidade_id=p_unidade;
  else
    if cfg.template is null or exists(select 1 from unnest(array['NOME_TUTOR','NOME_PET','NOME_EMPRESA','VALOR_EM_ABERTO']) tag where strpos(cfg.rascunho,'{{'||tag||'}}')=0) then
      raise exception using errcode='22023',message='TEMPLATE_OU_VALOR_AUSENTE';
    end if;
    codigo_modelo := 'COBRANCA_'||upper(replace(p_empresa::text||'_'||p_unidade::text,'-',''));
    insert into public.mensageria_modelos(codigo,nome,contexto) values(codigo_modelo,'Cobrança WhatsApp','atendimento')
      on conflict do nothing;
    select id into strict modelo from public.mensageria_modelos where mensageria_modelos.codigo=codigo_modelo for update;
    select coalesce(max(v.numero),0)+1 into v_numero from public.mensageria_modelo_versoes v where v.modelo_id=modelo;
    update public.mensageria_modelo_versoes set estado='arquivada' where modelo_id=modelo and estado='publicada';
    insert into public.mensageria_modelo_versoes(modelo_id,numero,estado,texto,criado_por)
      values(modelo,v_numero,'publicada',cfg.rascunho,auth.uid()) returning id into versao;
    insert into public.mensageria_regras(evento_codigo,modelo_versao_id,nome,ativo)
      values('CLIENTE_ENTROU_INADIMPLENCIA',versao,codigo_modelo,true)
      on conflict(evento_codigo,nome) do update set modelo_versao_id=excluded.modelo_versao_id;
    update mensageria_interna.whatsapp_cobranca_config set versao_id=versao,ativo=false,revisao=cfg.revisao+1
    where empresa_id=p_empresa and unidade_id=p_unidade;
  end if;
  return jsonb_build_object('ok',true);
end;
$$;
revoke all on function public.mensageria_central_producao(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.mensageria_central_producao(uuid,uuid,text,jsonb) to authenticated;

commit;
