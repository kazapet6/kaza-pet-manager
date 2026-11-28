begin;
set local lock_timeout='2s';

create table mensageria_interna.whatsapp_modelos_meta_submissoes (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null,
  unidade_id uuid not null,
  rascunho_id uuid not null references mensageria_interna.whatsapp_editor_publicacoes(rascunho_id),
  waba text not null check (waba ~ '^[0-9]{5,32}$'),
  nome text not null check (nome ~ '^kaza_editor_[a-f0-9]{32}$'),
  meta_id text check (meta_id ~ '^[0-9]{5,32}$'),
  criado_em timestamptz not null default clock_timestamp(),
  foreign key(empresa_id,unidade_id) references mensageria_interna.unidades(empresa_id,unidade_id),
  unique(waba,nome),
  unique(empresa_id,unidade_id,rascunho_id)
);

create table mensageria_interna.whatsapp_modelos_meta_estados (
  id bigint generated always as identity primary key,
  submissao_id uuid not null references mensageria_interna.whatsapp_modelos_meta_submissoes(id),
  estado text not null check (estado in (
    'RESERVADO','INCERTO','RECUSADO','APPROVED','IN_APPEAL','PENDING','REJECTED',
    'PENDING_DELETION','DELETED','DISABLED','PAUSED','LIMIT_EXCEEDED','ARCHIVED','UNKNOWN')),
  observado_em timestamptz not null default clock_timestamp()
);
create index whatsapp_modelos_meta_estados_ultima
  on mensageria_interna.whatsapp_modelos_meta_estados(submissao_id,id desc);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes enable row level security;
alter table mensageria_interna.whatsapp_modelos_meta_estados enable row level security;
revoke all on mensageria_interna.whatsapp_modelos_meta_submissoes,mensageria_interna.whatsapp_modelos_meta_estados
  from public,anon,authenticated,service_role;

create function mensageria_interna.whatsapp_modelos_meta_leitura(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' set statement_timeout='5s' as $$
declare r jsonb;
begin
  if auth.uid() is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_acao='modelo' then
    select jsonb_build_object('id',d.id,'evento',d.evento_codigo,'versao',d.versao,'texto',d.texto,
      'exemplos',coalesce((select jsonb_object_agg(v.codigo,v.exemplo) from public.mensageria_variaveis_catalogo v
        where e.contexto=any(v.contextos) and length(btrim(v.exemplo)) between 1 and 250),'{}'::jsonb))
      into r
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    join public.mensageria_eventos_catalogo e on e.codigo=d.evento_codigo
    where (d.empresa_id,d.unidade_id)=(p_empresa,p_unidade)
      and d.evento_codigo=p_dados->>'evento' and d.versao::text=p_dados->>'versao'
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO');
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
$$;
revoke all on function mensageria_interna.whatsapp_modelos_meta_leitura(uuid,uuid,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_modelos_meta_leitura(uuid,uuid,text,jsonb) to authenticated;
create function public.mensageria_modelos_meta_leitura(p_empresa uuid,p_unidade uuid,p_acao text,p_dados jsonb default '{}')
returns jsonb language sql security invoker set search_path='' as $$
  select mensageria_interna.whatsapp_modelos_meta_leitura(p_empresa,p_unidade,p_acao,p_dados)
$$;
revoke all on function public.mensageria_modelos_meta_leitura(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_modelos_meta_leitura(uuid,uuid,text,jsonb) to authenticated;

create function mensageria_interna.whatsapp_modelos_meta_gravar(
  p_empresa uuid,p_unidade uuid,p_waba text,p_acao text,p_rascunho uuid,p_submissao uuid,p_meta_id text,p_estado text
) returns jsonb language plpgsql security definer set search_path='' set lock_timeout='2s' set statement_timeout='5s' as $$
declare s mensageria_interna.whatsapp_modelos_meta_submissoes; anterior text;
begin
  if p_acao='reservar' then
    insert into mensageria_interna.whatsapp_modelos_meta_submissoes(empresa_id,unidade_id,rascunho_id,waba,nome)
    select d.empresa_id,d.unidade_id,d.id,p_waba,'kaza_editor_'||replace(d.id::text,'-','')
    from mensageria_interna.whatsapp_editor_rascunhos d
    join mensageria_interna.whatsapp_editor_publicacoes p on p.rascunho_id=d.id
    where (d.empresa_id,d.unidade_id,d.id)=(p_empresa,p_unidade,p_rascunho)
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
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
$$;
revoke all on function mensageria_interna.whatsapp_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text)
  from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text) to service_role;
create function public.mensageria_modelos_meta_gravar(p_empresa uuid,p_unidade uuid,p_waba text,p_acao text,
  p_rascunho uuid default null,p_submissao uuid default null,p_meta_id text default null,p_estado text default null)
returns jsonb language sql security invoker set search_path='' as $$
  select mensageria_interna.whatsapp_modelos_meta_gravar(p_empresa,p_unidade,p_waba,p_acao,p_rascunho,p_submissao,p_meta_id,p_estado)
$$;
revoke all on function public.mensageria_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.mensageria_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text) to service_role;
create function mensageria_interna.whatsapp_ativar_modelo_verificado(
  p_empresa uuid,p_unidade uuid,p_rascunho uuid,p_evento text,p_meta_id text,p_meta_nome text,p_meta_corpo text
) returns boolean language plpgsql security definer set search_path='' set lock_timeout='2s' as $$
declare instante timestamptz:=clock_timestamp();
begin
  if p_evento not in ('COMPROVANTE_AGENDAMENTO','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
    return false;
  end if;
  update mensageria_interna.whatsapp_regras_evento r set
    validada_em=instante,lote_ativo_desde=instante
  where (r.empresa_id,r.unidade_id,r.evento_codigo,r.modelo_rascunho_id)=(p_empresa,p_unidade,p_evento,p_rascunho)
    and r.meta_template_id=p_meta_id and r.meta_nome=p_meta_nome and r.meta_idioma='pt_BR' and r.meta_corpo=p_meta_corpo
    and r.lote_ativo_desde is null and r.janela_inicio<r.janela_fim
    and (p_evento<>'RESUMO_USO_PACOTE' or exists (
      select 1 from public.servicos s where s.id=r.servico_banho_id and s.ativo
    ));
  return found;
end;
$$;
revoke all on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text) to service_role;

-- A ativação continua sujeita à flag de rollout da Edge. Também falha no banco se
-- o modelo salvo mudou entre a consulta à Meta e a mudança de estado.
create function public.mensageria_ativar_modelo_verificado(
  p_empresa uuid,p_unidade uuid,p_rascunho uuid,p_evento text,p_meta_id text,p_meta_nome text,p_meta_corpo text
) returns boolean language plpgsql security invoker set search_path='' as $$
  begin
    return mensageria_interna.whatsapp_ativar_modelo_verificado(
      p_empresa,p_unidade,p_rascunho,p_evento,p_meta_id,p_meta_nome,p_meta_corpo);
  end;
$$;
revoke all on function public.mensageria_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.mensageria_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text) to service_role;

commit;
