-- RASCUNHO. NÃO APLICAR sem o "sim" do dono. Não foi aplicado em nenhum banco.
-- Ações administrativas de contrato: PAUSAR, RETOMAR, CANCELAR e EXCLUIR.
-- Reaproveita os estados que já existem: contratos.status (pausado, cancelado), contrato_ciclos.estado
-- (cancelado), crédito 'perdido', ocorrência 'cancelada', atendimento 'cancelado' (mesmo caminho do sistema,
-- com os gatilhos de crédito). Não muda texto de modelo da Meta nem regra de mensagem.
-- Quem pode executar: a checagem de administrador é feita na Edge Function (role internal + whatsapp_admin,
-- o mesmo padrão do resto do sistema). Estas funções ficam só para o service_role.
-- Rollback: contratos_acoes_admin_20261209_rollback.sql
begin;

do $guard$
begin
  if to_regclass('public.contrato_acoes_admin_auditoria') is not null
     or to_regprocedure('public.contrato_acao_admin(jsonb)') is not null then
    raise exception 'GUARDA: acoes administrativas de contrato ja existem';
  end if;
end $guard$;

-- Auditoria: sem chave estrangeira de propósito, para o registro de uma exclusão continuar existindo.
create table public.contrato_acoes_admin_auditoria (
  id uuid primary key default gen_random_uuid(),
  contrato_id uuid not null,
  acao text not null check (acao in ('pausar','retomar','cancelar','excluir')),
  usuario_id uuid not null,
  motivo text,
  resumo jsonb not null default '{}'::jsonb check (jsonb_typeof(resumo)='object'),
  chave_idempotencia uuid not null unique,
  resposta jsonb,
  created_at timestamptz not null default now(),
  check (acao not in ('cancelar','excluir') or nullif(btrim(motivo),'') is not null)
);
create index contrato_acoes_admin_auditoria_contrato_idx on public.contrato_acoes_admin_auditoria(contrato_id, created_at desc);
alter table public.contrato_acoes_admin_auditoria enable row level security;
revoke all on table public.contrato_acoes_admin_auditoria from public, anon, authenticated, service_role;

-- Prévia (só leitura): o que a ação afetaria e se a exclusão é permitida.
create or replace function public.contrato_acao_admin_previa(p_contrato_id uuid)
 returns jsonb
 language plpgsql
 stable
 security definer
 set search_path to 'pg_catalog'
as $function$
declare
  k public.contratos%rowtype;
  v_futuros int; v_andamento int; v_abertos int; v_concl int; v_pend int; v_cons int; v_perd int; v_legado int; v_decisao int;
  v_pag int; v_rec int; v_vinc int; v_msg_env int; v_out_env int; v_out_pend int; v_ciclos int;
  v_bloqueios text[] := '{}'::text[]; v_n_outros int;
begin
  select * into k from public.contratos where id=p_contrato_id;
  if not found then return null; end if;
  select count(distinct a.id) filter (where a.status in ('agendado','confirmado') and a.inicio_operacional_planejado>now()),
         count(distinct a.id) filter (where a.status in ('recebido','em_atendimento','aguardando_retirada','aguardando_entrega')),
         count(distinct a.id) filter (where a.status in ('agendado','confirmado')),
         count(distinct a.id) filter (where a.status='concluido')
    into v_futuros, v_andamento, v_abertos, v_concl
  from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id
  join public.atendimentos a on a.id=o.atendimento_id where ci.contrato_id=k.id;
  select count(*) filter (where u.estado_comercial in ('reservado','disponivel','aguardando_decisao')),
         count(*) filter (where u.estado_comercial='consumido'),
         count(*) filter (where u.estado_comercial='perdido'),
         count(*) filter (where u.estado_comercial='revisao_legado'),
         count(*) filter (where u.estado_comercial='aguardando_decisao')
    into v_pend, v_cons, v_perd, v_legado, v_decisao
  from public.contrato_ciclo_ocorrencia_itens u join public.contrato_ciclos ci on ci.id=u.ciclo_id where ci.contrato_id=k.id;
  select count(*) filter (where situacao_financeira in ('pago','parcial')), count(*) into v_pag, v_ciclos
    from public.contrato_ciclos where contrato_id=k.id;
  v_pag := v_pag + (select count(*) from public.contrato_eventos e where e.contrato_id=k.id and e.tipo='pagamento_integral_ciclo');
  select count(*) into v_rec from (
    select 1 from public.atendimento_recebimentos r where r.atendimento_id in (select o.atendimento_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=k.id and o.atendimento_id is not null)
    union all
    select 1 from public.atendimento_financeiro f where f.atendimento_id in (select o.atendimento_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=k.id and o.atendimento_id is not null)
  ) x;
  -- Outros módulos que prendem o atendimento (Natal, remoção de adicional): contam como financeiro/histórico.
  if to_regclass('natal_interna.pedidos') is not null then
    execute 'select count(*) from natal_interna.pedidos where atendimento_id in (select o.atendimento_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=$1 and o.atendimento_id is not null)'
      into v_n_outros using k.id;
    v_rec := v_rec + v_n_outros;
  end if;
  v_rec := v_rec + (select count(*) from public.atendimento_adicional_remocoes_058 d where d.atendimento_id in (select o.atendimento_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=k.id and o.atendimento_id is not null));
  select count(*) into v_vinc from public.contrato_reaproveitamentos_044 where contrato_id=k.id;
  select count(*) into v_msg_env from public.mensageria_mensagens m join public.mensageria_eventos e on e.id=m.evento_id
   where (e.contrato_id=k.id or e.atendimento_id in (select o.atendimento_id from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=k.id and o.atendimento_id is not null))
     and m.status not in ('pendente','cancelada');
  with ids as (
    select k.id::text as i union select ci.id::text from public.contrato_ciclos ci where ci.contrato_id=k.id
    union select o.atendimento_id::text from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos ci on ci.id=o.ciclo_id where ci.contrato_id=k.id and o.atendimento_id is not null)
  select count(*) filter (where q.estado not in ('pendente','bloqueada')), count(*) filter (where q.estado='pendente' and q.invalidado_em is null)
    into v_out_env, v_out_pend
  from mensageria_interna.whatsapp_outbox_eventos q
  where q.snapshot->>'contrato_id'=k.id::text or q.snapshot->>'ciclo_id' in (select i from ids) or q.snapshot->>'atendimento_id' in (select i from ids);

  if v_concl>0 then v_bloqueios:=array_append(v_bloqueios,'atendimento_concluido'); end if;
  if v_cons>0 then v_bloqueios:=array_append(v_bloqueios,'credito_consumido'); end if;
  if v_perd>0 or v_legado>0 or v_decisao>0 then v_bloqueios:=array_append(v_bloqueios,'credito_com_decisao_ou_historico'); end if;
  if v_pag>0 then v_bloqueios:=array_append(v_bloqueios,'pagamento_confirmado'); end if;
  if v_rec>0 then v_bloqueios:=array_append(v_bloqueios,'financeiro_lancado'); end if;
  if v_vinc>0 then v_bloqueios:=array_append(v_bloqueios,'credito_reaproveitado'); end if;
  if v_msg_env>0 or v_out_env>0 then v_bloqueios:=array_append(v_bloqueios,'mensagem_ja_enviada'); end if;
  if v_ciclos>1 then v_bloqueios:=array_append(v_bloqueios,'varios_ciclos'); end if;
  return jsonb_build_object('contratoId',k.id,'status',k.status,'renovacaoAutomatica',k.renovacao_automatica,'petNome',k.pet_nome_snapshot,
    'agendamentosFuturos',v_futuros,'agendamentosEmAbertoTotal',v_abertos,'agendamentosEmAndamento',v_andamento,
    'atendimentosConcluidos',v_concl,'ciclos',v_ciclos,
    'creditos',jsonb_build_object('pendentes',v_pend,'consumidos',v_cons,'perdidos',v_perd,'revisaoHistorica',v_legado,'aguardandoDecisao',v_decisao),
    'eventosWhatsappPendentes',v_out_pend,'excluivel',cardinality(v_bloqueios)=0,'bloqueiosExclusao',to_jsonb(v_bloqueios));
end;
$function$;
revoke all on function public.contrato_acao_admin_previa(uuid) from public, anon, authenticated;
grant execute on function public.contrato_acao_admin_previa(uuid) to service_role;

-- Ação administrativa. Uma transação só; idempotente pela chave; a checagem de administrador é da Edge Function.
create or replace function public.contrato_acao_admin(p_intencao jsonb)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog'
as $function$
declare
  v_acao text := p_intencao->>'acao';
  v_contrato_id uuid; v_usuario uuid; v_chave uuid;
  v_motivo text := nullif(btrim(p_intencao->>'motivo'),'');
  v_avisar boolean := coalesce((p_intencao->>'avisarCliente')::boolean,false);
  v_cancelar_futuros boolean := coalesce(p_intencao->>'agendamentos','manter')='cancelar';
  v_data_ciclo date := nullif(p_intencao->>'dataProximoCiclo','')::date;
  k public.contratos%rowtype;
  v_previa jsonb; v_resp jsonb; v_resumo jsonb := '{}'::jsonb; v_exist public.contrato_acoes_admin_auditoria%rowtype;
  r record; v_n int := 0; v_n2 int := 0; v_n3 int := 0; v_n4 int := 0;
  v_ciclos uuid[]; v_ocs uuid[]; v_atends uuid[]; v_grupos uuid[]; v_trig record; v_desligados text[] := '{}'::text[];
begin
  if current_setting('transaction_isolation')<>'read committed' then raise exception 'COMERCIAL_EXIGE_READ_COMMITTED'; end if;
  if v_acao is null or v_acao not in ('pausar','retomar','cancelar','excluir') then
    return jsonb_build_object('status','invalido','codigo','ACAO_INVALIDA','mensagem','Ação inválida.'); end if;
  v_contrato_id := nullif(p_intencao->>'contratoId','')::uuid; v_usuario := nullif(p_intencao->>'usuarioId','')::uuid;
  v_chave := nullif(p_intencao->>'chaveIdempotencia','')::uuid;
  if v_contrato_id is null or v_usuario is null or v_chave is null then
    return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Dados da ação inválidos.'); end if;
  if v_acao in ('cancelar','excluir') and v_motivo is null then
    return jsonb_build_object('status','invalido','codigo','MOTIVO_OBRIGATORIO','mensagem','Informe o motivo.'); end if;

  -- Idempotência: repetir o clique devolve o mesmo resultado, sem refazer nada.
  perform pg_advisory_xact_lock(hashtextextended('contrato:acao:'||v_chave::text,0));
  select * into v_exist from public.contrato_acoes_admin_auditoria where chave_idempotencia=v_chave;
  if found then
    if v_exist.contrato_id<>v_contrato_id or v_exist.acao<>v_acao then
      return jsonb_build_object('status','invalido','codigo','IDEMPOTENCIA_CONFLITANTE','mensagem','A chave pertence a outra operação.'); end if;
    return coalesce(v_exist.resposta,'{}'::jsonb)||jsonb_build_object('reutilizado',true);
  end if;

  perform public.bloquear_contratos_comerciais_043(ARRAY[v_contrato_id],false);
  select * into k from public.contratos where id=v_contrato_id for update;
  if not found then return jsonb_build_object('status','invalido','codigo','CONTRATO_NAO_ENCONTRADO','mensagem','Contrato não encontrado.'); end if;
  v_previa := public.contrato_acao_admin_previa(v_contrato_id);

  select coalesce(array_agg(id),'{}'::uuid[]) into v_ciclos from public.contrato_ciclos where contrato_id=k.id;
  perform set_config('kaza.credito_usuario_id',v_usuario::text,true);
  perform set_config('kaza.credito_motivo',coalesce(v_motivo,''),true);

  ------------------------------------------------------------------ PAUSAR
  if v_acao='pausar' then
    if k.status='pausado' then return jsonb_build_object('status','atualizado','codigo','JA_PAUSADO','mensagem','O contrato já está pausado.','reutilizado',true); end if;
    if k.status<>'ativo' then return jsonb_build_object('status','invalido','codigo','STATUS_NAO_PERMITE','mensagem','Só é possível pausar um contrato ativo.'); end if;
    perform set_config('kaza.credito_origem','pausa_contrato',true);
    if v_cancelar_futuros then
      for r in select distinct a.id from public.contrato_ciclo_ocorrencias o join public.atendimentos a on a.id=o.atendimento_id
               where o.ciclo_id=any(v_ciclos) and a.status in ('agendado','confirmado') and a.inicio_operacional_planejado>now() loop
        update public.atendimentos set status='cancelado' where id=r.id; v_n:=v_n+1;
      end loop;
    end if;
    update public.contratos set status='pausado', pausado_em=now() where id=k.id;
    insert into public.contrato_eventos(contrato_id,tipo,detalhes,registrado_por)
      values(k.id,'contrato_pausado',jsonb_build_object('motivo',v_motivo,'agendamentosCancelados',v_n),v_usuario);
    v_resumo := jsonb_build_object('agendamentosCancelados',v_n,'agendamentosMantidos',coalesce((v_previa->>'agendamentosFuturos')::int,0)-v_n);
    set constraints all immediate;
    -- Pausado não gera mensagem de pacote nova.
    update mensageria_interna.whatsapp_outbox_eventos q set invalidado_em=now()
     where q.invalidado_em is null and q.estado='pendente' and q.evento_codigo in ('PACOTE_ATIVADO','PACOTE_RENOVADO')
       and (q.snapshot->>'contrato_id'=k.id::text or q.snapshot->>'ciclo_id'=any(select x::text from unnest(v_ciclos) x));
    get diagnostics v_n2 = row_count;
    if v_cancelar_futuros and not v_avisar then
      update mensageria_interna.whatsapp_outbox_eventos q set invalidado_em=now()
       where q.invalidado_em is null and q.estado='pendente' and q.evento_codigo='AGENDAMENTO_CANCELADO'
         and q.snapshot->>'atendimento_id'=any(select o.atendimento_id::text from public.contrato_ciclo_ocorrencias o where o.ciclo_id=any(v_ciclos) and o.atendimento_id is not null);
    end if;
    v_resumo := v_resumo||jsonb_build_object('mensagensDePacoteInvalidadas',v_n2);

  ------------------------------------------------------------------ RETOMAR
  elsif v_acao='retomar' then
    if k.status='ativo' then return jsonb_build_object('status','atualizado','codigo','JA_ATIVO','mensagem','O contrato já está ativo.','reutilizado',true); end if;
    if k.status<>'pausado' then return jsonb_build_object('status','invalido','codigo','STATUS_NAO_PERMITE','mensagem','Só é possível retomar um contrato pausado.'); end if;
    if v_data_ciclo is not null and (v_data_ciclo<(now() at time zone k.timezone_snapshot)::date or extract(dow from v_data_ciclo)::int<>k.dia_semana_fixo) then
      return jsonb_build_object('status','invalido','codigo','DATA_INVALIDA','mensagem','A data do próximo ciclo deve ser de hoje em diante e cair no dia da semana do contrato.'); end if;
    update public.contratos set status='ativo', pausado_em=null where id=k.id;
    insert into public.contrato_eventos(contrato_id,tipo,detalhes,registrado_por)
      values(k.id,'contrato_retomado',jsonb_build_object('motivo',v_motivo,'dataProximoCiclo',v_data_ciclo),v_usuario);
    -- Nenhum ciclo retroativo é criado. A data informada fica registrada; o próximo ciclo é criado pela renovação existente.
    v_resumo := jsonb_build_object('dataProximoCiclo',v_data_ciclo,'ciclosRetroativosCriados',0);

  ------------------------------------------------------------------ CANCELAR
  elsif v_acao='cancelar' then
    if k.status='cancelado' then return jsonb_build_object('status','atualizado','codigo','JA_CANCELADO','mensagem','O contrato já está cancelado.','reutilizado',true); end if;
    if k.status not in ('ativo','pausado','bloqueado_inadimplencia') then
      return jsonb_build_object('status','invalido','codigo','STATUS_NAO_PERMITE','mensagem','Este contrato não pode ser cancelado no estado atual.'); end if;
    if coalesce((v_previa->>'agendamentosEmAndamento')::int,0)>0 then
      return jsonb_build_object('status','invalido','codigo','ATENDIMENTO_EM_ANDAMENTO','mensagem','Há atendimento deste contrato em andamento. Conclua ou cancele esse atendimento antes.'); end if;
    perform set_config('kaza.credito_origem','cancelamento_contrato',true);
    -- 1) Agendamentos ainda não concluídos: mesmo caminho do sistema (libera o crédito reservado).
    select coalesce(array_agg(o.atendimento_id),'{}'::uuid[]) into v_atends from public.contrato_ciclo_ocorrencias o where o.ciclo_id=any(v_ciclos) and o.atendimento_id is not null;
    for r in select distinct a.id from public.contrato_ciclo_ocorrencias o join public.atendimentos a on a.id=o.atendimento_id
             where o.ciclo_id=any(v_ciclos) and a.status in ('agendado','confirmado') loop
      update public.atendimentos set status='cancelado' where id=r.id; v_n:=v_n+1;
    end loop;
    -- 2) Ocorrências ainda sem atendimento: crédito reservado volta a disponível e a ocorrência é cancelada.
    for r in select u.ocorrencia_id, u.contrato_item_id, u.ciclo_id, u.estado_comercial from public.contrato_ciclo_ocorrencia_itens u
             join public.contrato_ciclo_ocorrencias o on o.id=u.ocorrencia_id
             where u.ciclo_id=any(v_ciclos) and o.estado='reservada' and o.atendimento_id is null and u.estado_comercial='reservado' loop
      update public.contrato_ciclo_ocorrencia_itens set estado_comercial='disponivel',estado_comercial_versao=estado_comercial_versao+1,estado_comercial_atualizado_em=statement_timestamp()
       where ocorrencia_id=r.ocorrencia_id and contrato_item_id=r.contrato_item_id;
      insert into public.contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,tipo,responsavel_id,motivo)
        values(r.ocorrencia_id,r.contrato_item_id,r.ciclo_id,null,'reservado','disponivel','atendimento_cancelado_credito_liberado',v_usuario,v_motivo);
    end loop;
    update public.contrato_ciclo_ocorrencias set estado='cancelada' where ciclo_id=any(v_ciclos) and estado='reservada' and atendimento_id is null;
    -- 3) Créditos pendentes viram "perdido" (estado que já existe), com histórico.
    for r in select u.ocorrencia_id, u.contrato_item_id, u.ciclo_id, u.estado_comercial from public.contrato_ciclo_ocorrencia_itens u
             where u.ciclo_id=any(v_ciclos) and u.estado_comercial in ('disponivel','aguardando_decisao') order by u.ocorrencia_id, u.contrato_item_id loop
      update public.contrato_ciclo_ocorrencia_itens set estado_comercial='perdido',estado_comercial_versao=estado_comercial_versao+1,estado_comercial_atualizado_em=statement_timestamp()
       where ocorrencia_id=r.ocorrencia_id and contrato_item_id=r.contrato_item_id;
      insert into public.contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,tipo,responsavel_id,motivo)
        values(r.ocorrencia_id,r.contrato_item_id,r.ciclo_id,public.atendimento_credito_044(r.ocorrencia_id,r.contrato_item_id),r.estado_comercial,'perdido',
               case when r.estado_comercial='disponivel' then 'credito_perdido_encerramento' else 'credito_perdido_falta' end,v_usuario,v_motivo);
      v_n2:=v_n2+1;
    end loop;
    -- 4) Ciclos abertos encerram; renovação automática desliga; contrato cancelado.
    update public.contrato_ciclos set estado='cancelado', motivo_revisao=null, encerramento_pendente=false, versao_creditos=versao_creditos+1
     where contrato_id=k.id and estado in ('reservado','requer_revisao','em_andamento');
    get diagnostics v_n3 = row_count;
    update public.contratos set status='cancelado', cancelado_em=now(), motivo_cancelamento=v_motivo, cancelado_por=v_usuario, renovacao_automatica=false, pausado_em=null where id=k.id;
    insert into public.contrato_eventos(contrato_id,tipo,detalhes,registrado_por)
      values(k.id,'contrato_cancelado',jsonb_build_object('motivo',v_motivo,'agendamentosCancelados',v_n,'creditosPerdidos',v_n2,'avisouCliente',v_avisar),v_usuario);
    -- 5) Mensagens pendentes: o aviso de cancelamento só sai se o administrador pediu.
    set constraints all immediate;
    update mensageria_interna.whatsapp_outbox_eventos q set invalidado_em=now()
     where q.invalidado_em is null and q.estado='pendente'
       and (q.evento_codigo<>'AGENDAMENTO_CANCELADO' or not v_avisar)
       and (q.snapshot->>'contrato_id'=k.id::text or q.snapshot->>'ciclo_id'=any(select x::text from unnest(v_ciclos) x)
            or q.snapshot->>'atendimento_id'=any(select x::text from unnest(v_atends) x));
    get diagnostics v_n4 = row_count;
    update public.mensageria_mensagens m set status='cancelada', cancelamento_motivo='contrato_cancelado'
      from public.mensageria_eventos e where m.evento_id=e.id and e.contrato_id=k.id and m.status='pendente';
    v_resumo := jsonb_build_object('agendamentosCancelados',v_n,'creditosPerdidos',v_n2,'ciclosEncerrados',v_n3,'eventosWhatsappInvalidados',v_n4,'avisouCliente',v_avisar);

  ------------------------------------------------------------------ EXCLUIR
  else
    if not coalesce((v_previa->>'excluivel')::boolean,false) then
      return jsonb_build_object('status','invalido','codigo','CONTRATO_COM_HISTORICO','mensagem','Este contrato já tem histórico. Use Cancelar.','bloqueios',v_previa->'bloqueiosExclusao'); end if;
    if lower(btrim(coalesce(p_intencao->>'confirmacaoNomePet','')))<>lower(btrim(k.pet_nome_snapshot)) then
      return jsonb_build_object('status','invalido','codigo','NOME_PET_DIVERGENTE','mensagem','Digite o nome do pet exatamente como está no contrato.'); end if;
    select coalesce(array_agg(o.id),'{}'::uuid[]), coalesce(array_agg(distinct o.atendimento_id) filter (where o.atendimento_id is not null),'{}'::uuid[])
      into v_ocs, v_atends from public.contrato_ciclo_ocorrencias o where o.ciclo_id=any(v_ciclos);
    select coalesce(array_agg(distinct a.grupo_agendamento_id) filter (where a.grupo_agendamento_id is not null),'{}'::uuid[]) into v_grupos from public.atendimentos a where a.id=any(v_atends);
    -- Os históricos "só acrescenta" travam o DELETE. Só para estas tabelas e só nesta transação, o gatilho é
    -- desligado e religado antes do fim (a transação desfaz tudo se algo falhar).
    for v_trig in select c.relname, t.tgname from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace
                  where n.nspname='public' and not t.tgisinternal and t.tgname ~ '(imutav|append_only)'
                    and c.relname in ('contrato_credito_eventos','contrato_eventos','contrato_itens','contrato_item_regras_aplicadas','atendimento_status_eventos') loop
      execute format('alter table public.%I disable trigger %I',v_trig.relname,v_trig.tgname);
      v_desligados := v_desligados||format('%s.%s',v_trig.relname,v_trig.tgname);
    end loop;
    -- mensagens ainda não enviadas
    delete from mensageria_interna.whatsapp_outbox_tentativas where evento_id in (select q.id from mensageria_interna.whatsapp_outbox_eventos q
      where q.snapshot->>'contrato_id'=k.id::text or q.snapshot->>'ciclo_id'=any(select x::text from unnest(v_ciclos) x) or q.snapshot->>'atendimento_id'=any(select x::text from unnest(v_atends) x));
    delete from mensageria_interna.whatsapp_outbox_eventos q
      where q.snapshot->>'contrato_id'=k.id::text or q.snapshot->>'ciclo_id'=any(select x::text from unnest(v_ciclos) x) or q.snapshot->>'atendimento_id'=any(select x::text from unnest(v_atends) x);
    get diagnostics v_n4 = row_count;
    delete from public.mensageria_mensagens m using public.mensageria_eventos e where m.evento_id=e.id and (e.contrato_id=k.id or e.atendimento_id=any(v_atends));
    delete from public.mensageria_eventos e where e.contrato_id=k.id or e.atendimento_id=any(v_atends);
    -- crédito, ocorrências, atendimentos, grupos
    delete from public.contrato_credito_eventos where ciclo_id=any(v_ciclos);
    delete from public.contrato_ciclo_ocorrencia_itens where ciclo_id=any(v_ciclos);
    delete from public.contrato_ciclo_ocorrencias where ciclo_id=any(v_ciclos);
    get diagnostics v_n = row_count;
    delete from public.atendimento_status_eventos where atendimento_id=any(v_atends);
    delete from public.atendimentos where id=any(v_atends);
    get diagnostics v_n2 = row_count;
    delete from public.grupos_agendamento g where g.id=any(v_grupos) and not exists(select 1 from public.atendimentos a where a.grupo_agendamento_id=g.id);
    get diagnostics v_n3 = row_count;
    -- contrato e dependentes
    delete from public.contrato_renovacoes_idempotentes_043 where ciclo_anterior_id=any(v_ciclos) or ciclo_sucessor_id=any(v_ciclos);
    delete from public.contrato_operacoes_idempotentes where contrato_id=k.id;
    delete from public.contrato_ciclos where contrato_id=k.id;
    delete from public.contrato_eventos where contrato_id=k.id;
    delete from public.contrato_item_regras_aplicadas where contrato_item_id in (select id from public.contrato_itens where contrato_id=k.id);
    delete from public.contrato_itens where contrato_id=k.id;
    delete from public.contratos where id=k.id;
    for v_trig in select split_part(x,'.',1) as relname, split_part(x,'.',2) as tgname from unnest(v_desligados) x loop
      execute format('alter table public.%I enable trigger %I',v_trig.relname,v_trig.tgname);
    end loop;
    v_resumo := jsonb_build_object('ciclos',v_ciclos,'ocorrenciasApagadas',v_n,'agendamentosApagados',v_n2,'gruposApagados',v_n3,'eventosWhatsappApagados',v_n4,'petNome',k.pet_nome_snapshot,'pacote',k.pacote_nome_snapshot);
  end if;

  v_resp := jsonb_build_object('status','atualizado','acao',v_acao,'contratoId',v_contrato_id,'resumo',v_resumo);
  insert into public.contrato_acoes_admin_auditoria(contrato_id,acao,usuario_id,motivo,resumo,chave_idempotencia,resposta)
    values(v_contrato_id,v_acao,v_usuario,v_motivo,v_resumo,v_chave,v_resp);
  return v_resp;
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
  return jsonb_build_object('status','invalido','codigo','INTENCAO_INVALIDA','mensagem','Dados da ação inválidos.');
end;
$function$;
revoke all on function public.contrato_acao_admin(jsonb) from public, anon, authenticated;
grant execute on function public.contrato_acao_admin(jsonb) to service_role;

commit;
