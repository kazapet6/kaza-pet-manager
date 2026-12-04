-- HML APENAS. Sem configuração, credencial ou transporte.
set local lock_timeout='2s';
insert into public.mensageria_eventos_catalogo(codigo,label,contexto,status,conectavel,descricao) values
('PACOTE_ATIVADO','Pacote ativado','contrato','reservado',false,'Evento definido para conexão futura com contratos.'),
('PACOTE_RENOVADO','Pacote renovado','contrato','reservado',false,'Renovação efetiva com identificação do novo ciclo.'),
('RESUMO_USO_PACOTE','Resumo de utilização do pacote','pacotes','reservado',false,'Consumo efetivo e idempotente de crédito.'),
('ULTIMO_BANHO_PACOTE','Último banho do pacote','pacotes','reservado',false,'Último crédito efetivamente consumido no ciclo.')
on conflict(codigo) do nothing;
insert into public.mensageria_variaveis_catalogo(codigo,label,contextos,tipo,exemplo,obrigatoria,tratamento_ausencia,descricao_fonte) values
('BANHOS_RESTANTES','Banhos restantes',array['pacotes']::text[],'numero','2',false,'erro','Créditos reservados ou disponíveis do serviço de banho.'),
('BANHOS_UTILIZADOS','Banhos utilizados',array['pacotes']::text[],'numero','2',false,'erro','Créditos consumidos na visão comercial do ciclo.'),
('DATA_INICIO_CICLO','Data de início do ciclo',array['pacotes','contrato']::text[],'data','01/12/2026',false,'erro','Data âncora do ciclo.'),
('DATA_PROXIMO_BANHO','Data do próximo banho',array['pacotes']::text[],'data','15/12/2026',false,'omitido','Próximo crédito com atendimento futuro agendado ou confirmado.'),
('DIA_FIXO','Dia fixo',array['contrato']::text[],'texto','Sexta-feira',false,'vazio','contratos.dia_semana_fixo'),
('HORARIO_FIXO','Horário fixo',array['contrato']::text[],'hora','15:00',false,'vazio','contratos.horario_fixo'),
('HORARIO_PROXIMO_BANHO','Horário do próximo banho',array['pacotes']::text[],'hora','14:00',false,'omitido','Início operacional planejado do atendimento futuro do crédito de banho.'),
('ID_CLIENTE','ID do cliente',array['agenda','atendimento','pacotes','contrato']::text[],'id','cli_001',false,'vazio','clientes.id textual'),
('ID_PET','ID do pet',array['agenda','atendimento','pacotes','contrato']::text[],'id','pet_001',false,'vazio','pets.id textual'),
('NOME_EMPRESA','Nome da empresa',array['agenda','atendimento','pacotes','contrato']::text[],'texto','KAZA PET',true,'erro','mensageria_empresa.nome'),
('NOME_PACOTE','Nome do pacote',array['pacotes','contrato']::text[],'texto','Banho semanal',false,'vazio','pacotes.nome'),
('NOME_PET','Nome do pet',array['agenda','atendimento','pacotes','contrato']::text[],'texto','Luna',true,'erro','pets.nome'),
('NOME_TUTOR','Nome do tutor',array['agenda','atendimento','pacotes','contrato']::text[],'texto','Mariana Souza',true,'erro','clientes.nome'),
('SALDO_CREDITOS','Saldo de créditos de banho',array['pacotes']::text[],'numero','2',false,'erro','Créditos reservados ou disponíveis do serviço de banho.'),
('STATUS_PAGAMENTO','Situação do pagamento',array['pacotes','contrato']::text[],'texto','Pago',false,'erro','Situação financeira do ciclo.'),
('TELEFONE_EMPRESA','Telefone da empresa',array['agenda','atendimento','pacotes','contrato']::text[],'texto','(11) 99999-0000',false,'vazio','mensageria_empresa.telefone'),
('TOTAL_BANHOS_PACOTE','Total de banhos do ciclo',array['pacotes']::text[],'numero','4',false,'erro','Créditos do serviço de banho no ciclo.'),
('VALOR_CONTRATO','Valor do contrato',array['contrato']::text[],'moeda','R$ 240,00',false,'vazio','contratos.valor_contratado'),
('VALOR_PACOTE','Valor calculado do pacote',array['pacotes','contrato']::text[],'moeda','R$ 100,00',false,'erro','Valor calculado gravado no contrato.')
on conflict(codigo) do update set contextos=array(select distinct x from unnest(public.mensageria_variaveis_catalogo.contextos||excluded.contextos) x order by x);
CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_administrar(p_empresa uuid, p_unidade uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(auth.jwt()->'app_metadata'->>'role'='internal'
    and auth.jwt()->'app_metadata'->'whatsapp_admin'='true'::jsonb,false)
    and exists(select 1 from mensageria_interna.acessos_unidades
      where usuario_id=auth.uid() and empresa_id=p_empresa and unidade_id=p_unidade)
$function$;
revoke all on function mensageria_interna.whatsapp_administrar(uuid,uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_normalizar_br(p_numero text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
with n as (select regexp_replace(coalesce(p_numero,''),'[^0-9]','','g') d),
 e as (select case when length(d) in (10,11) then '55'||d else d end d from n)
select case when d ~ '^55[1-9][0-9]([2-9][0-9]{7}|9[0-9]{8})$' then '+'||d else null end from e
$function$;
revoke all on function mensageria_interna.whatsapp_normalizar_br(text) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_primeiro_nome(p_nome text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case when token=upper(token) then initcap(lower(token)) else token end
  from (select coalesce(substring(p_nome from '[^[:space:]]+'),'cliente') as token) t
$function$;
revoke all on function mensageria_interna.whatsapp_primeiro_nome(text) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_outbox_liberada(p_empresa uuid, p_unidade uuid, p_snapshot jsonb, p_ocorrido timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(select 1 from mensageria_interna.whatsapp_outbox_config c
 join public.atendimentos a on a.id::text=p_snapshot->>'atendimento_id'
 join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
 where (c.empresa_id,c.unidade_id)=(p_empresa,p_unidade) and p_ocorrido>=c.inicio_em
 and (c.modo='comercial' or (c.modo='piloto' and c.expira_em>clock_timestamp() and c.cliente_teste=g.cliente_id)))
$function$;
revoke all on function mensageria_interna.whatsapp_outbox_liberada(uuid,uuid,jsonb,timestamp with time zone) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_destinatario_comercial_ok(p_empresa uuid, p_unidade uuid, p_destinatario uuid, p_criado_em timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select exists(
   select 1 from public.mensageria_destinatarios d
   join public.clientes c on c.id=d.cliente_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=c.id and u.empresa_id=p_empresa and u.unidade_id=p_unidade
   join mensageria_interna.whatsapp_comercial_config cfg on cfg.empresa_id=u.empresa_id and cfg.unidade_id=u.unidade_id
   join lateral (select a.* from mensageria_interna.whatsapp_consentimentos a where a.cliente_id=c.id order by a.registrado_em desc,a.id desc limit 1) a on true
   where d.id=p_destinatario and d.ativo and d.consentimento and cfg.ativo
     and p_criado_em>=cfg.inicio_operacao and p_criado_em>=a.registrado_em
     and (cfg.cliente_teste is null or (d.cliente_id=cfg.cliente_teste and cfg.teste_expira_em>clock_timestamp()))
     and a.permitido and a.destinatario_id=d.id and (a.empresa_id,a.unidade_id)=(p_empresa,p_unidade)
     and d.telefone=mensageria_interna.whatsapp_normalizar_br(c.whatsapp)
     and a.telefone_hash=encode(sha256(convert_to(d.telefone,'UTF8')),'hex')
 )
$function$;
revoke all on function mensageria_interna.whatsapp_destinatario_comercial_ok(uuid,uuid,uuid,timestamp with time zone) from public,anon,authenticated,service_role;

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
$function$;
revoke all on function mensageria_interna.whatsapp_outbox_piloto_disponivel(uuid,uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_snapshot_uso_credito(p_ciclo uuid, p_servico uuid, p_atendimento uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with creditos as materialized (
    select c.ocorrencia_id,c.estado_comercial,c.atendimento_atual_id
    from public.contrato_creditos_contexto_044 c
    where c.ciclo_id=p_ciclo and c.servico_id=p_servico
  ), contagens as (
    select count(*) total,
      count(*) filter (where estado_comercial='consumido') consumidos,
      count(*) filter (where estado_comercial in ('disponivel','reservado')) disponiveis
    from creditos
  ), proximo as (
    select (a.inicio_operacional_planejado at time zone 'America/Sao_Paulo')::date as data_banho,
      to_char(a.inicio_operacional_planejado at time zone 'America/Sao_Paulo','HH24:MI') as horario_banho
    from creditos c join public.atendimentos a on a.id=c.atendimento_atual_id
    where c.estado_comercial='reservado' and a.status in ('agendado','confirmado')
      and a.inicio_operacional_planejado>statement_timestamp()
    order by a.inicio_operacional_planejado,c.ocorrencia_id limit 1
  )
  select jsonb_build_object(
    'NOME_PACOTE',k.pacote_nome_snapshot,'NOME_PET',coalesce(nullif(a.pet_nome_snapshot,''),k.pet_nome_snapshot),
    'NOME_TUTOR',c.nome,'NOME_EMPRESA',empresa.nome,
    'SALDO_CREDITOS',ct.disponiveis,'TOTAL_BANHOS_PACOTE',ct.total,'BANHOS_UTILIZADOS',ct.consumidos,
    'BANHOS_RESTANTES',ct.disponiveis,
    'STATUS_PAGAMENTO',ci.situacao_financeira,'VALOR_PACOTE',k.valor_pacote_calculado_snapshot,
    'VALOR_CONTRATO',k.valor_contratado,'DATA_INICIO_CICLO',ci.data_ancora_pretendida,
    'DATA_PROXIMO_BANHO',p.data_banho,'HORARIO_PROXIMO_BANHO',p.horario_banho
  )
  from public.contrato_ciclos ci
  join public.contratos k on k.id=ci.contrato_id
  join public.clientes c on c.id=k.cliente_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.empresas empresa on empresa.id=u.empresa_id
  join public.atendimentos a on a.id=p_atendimento and a.pet_id=k.pet_id and a.status='concluido'
  cross join contagens ct left join proximo p on true
  where ci.id=p_ciclo and exists (
    select 1 from creditos c where c.atendimento_atual_id=a.id and c.estado_comercial='consumido'
  )
$function$;
revoke all on function mensageria_interna.whatsapp_snapshot_uso_credito(uuid,uuid,uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_contexto_ciclo_pacote(p_empresa uuid, p_unidade uuid, p_ciclo uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
select jsonb_build_object(
 'contrato_id',c.id,'ciclo_id',ci.id,'numero_ciclo',ci.numero,
 'nome_pacote',c.pacote_nome_snapshot,'nome_tutor',cl.nome,'nome_pet',c.pet_nome_snapshot,
 'valor_contratado',c.valor_contratado,'situacao_financeira',ci.situacao_financeira,
 'renovacao_automatica',c.renovacao_automatica,'modalidade',ci.modalidade_transporte_pretendida,
 'itens',(select jsonb_agg(jsonb_build_object('servico',i.servico_nome_snapshot,'quantidade',i.quantidade_por_ciclo) order by i.ordem_snapshot,i.id) from public.contrato_itens i where i.contrato_id=c.id),
 'agendamentos',(select jsonb_agg(jsonb_build_object('data',g.data_operacional,'horario',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_inicio_snapshot,'HH24:MI') else to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI') end,'fim_transporte',case when g.modalidade='taxidog' then to_char(g.taxidog_coleta_fim_snapshot,'HH24:MI') else null end,'estado',a.status,'servicos',(select jsonb_agg(i.servico_nome_snapshot order by i.ordem_snapshot,i.id) from public.contrato_ciclo_ocorrencia_itens oi join public.contrato_itens i on i.id=oi.contrato_item_id where oi.ocorrencia_id=oc.id)) order by g.data_operacional,g.horario_chegada_comprometido,oc.ordem)
 from public.contrato_ciclo_ocorrencias oc join public.atendimentos a on a.id=oc.atendimento_id join public.grupos_agendamento g on g.id=a.grupo_agendamento_id where oc.ciclo_id=ci.id)
 )
from public.contrato_ciclos ci join public.contratos c on c.id=ci.contrato_id join public.clientes cl on cl.id=c.cliente_id
where ci.id=p_ciclo and c.status='ativo' and ci.estado in ('reservado','em_andamento','concluido') and ci.materializacao_estado='materializado'
and exists(select 1 from mensageria_interna.clientes_unidades u where u.cliente_id=c.cliente_id and (u.empresa_id,u.unidade_id)=(p_empresa,p_unidade))
and exists(select 1 from public.contrato_ciclo_ocorrencias oc where oc.ciclo_id=ci.id)
and not exists(select 1 from public.contrato_ciclo_ocorrencias oc left join public.atendimentos a on a.id=oc.atendimento_id left join public.grupos_agendamento g on g.id=a.grupo_agendamento_id where oc.ciclo_id=ci.id and (a.id is null or g.id is null or g.cliente_id is distinct from c.cliente_id or a.pet_id is distinct from c.pet_id))
$function$;
revoke all on function mensageria_interna.whatsapp_contexto_ciclo_pacote(uuid,uuid,uuid) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_registrar_evento(p_empresa uuid, p_unidade uuid, p_evento text, p_ocorrencia text, p_ocorrido timestamp with time zone, p_snapshot jsonb, p_disponivel timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare v_id uuid;
begin
  -- Banhos materializados por um ciclo pertencem ao resumo do ciclo, nunca ao comprovante avulso.
  if p_evento in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG') and exists (
    select 1 from public.contrato_ciclo_ocorrencias oc where oc.atendimento_id::text=p_snapshot->>'atendimento_id'
  ) then return null; end if;
  insert into mensageria_interna.whatsapp_outbox_eventos(
    empresa_id,unidade_id,evento_codigo,ocorrencia,ocorrido_em,disponivel_em,snapshot
  )
  select r.empresa_id,r.unidade_id,r.evento_codigo,p_ocorrencia,p_ocorrido,greatest(p_ocorrido,p_disponivel),p_snapshot
  from mensageria_interna.whatsapp_regras_evento r
  where (r.empresa_id,r.unidade_id,r.evento_codigo)=(p_empresa,p_unidade,p_evento)
    and mensageria_interna.whatsapp_outbox_liberada(p_empresa,p_unidade,p_snapshot,p_ocorrido)
    and r.lote_ativo_desde is not null and p_ocorrido>=r.lote_ativo_desde and p_ocorrido<=clock_timestamp()
  on conflict (empresa_id,unidade_id,evento_codigo,ocorrencia) do nothing
  returning id into v_id;
  return v_id;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_registrar_evento(uuid,uuid,text,text,timestamp with time zone,jsonb,timestamp with time zone) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_uso_credito()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record; contexto jsonb;
begin
  if new.estado_novo<>'consumido' or new.estado_anterior is not distinct from new.estado_novo
      or new.atendimento_id is null then return null; end if;

  select u.empresa_id,u.unidade_id,r.servico_banho_id into escopo
  from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
  join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
  join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
  join mensageria_interna.whatsapp_regras_evento r using (empresa_id,unidade_id)
  where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE'
    and r.servico_banho_id=i.servico_id
    and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde;
  if not found then return null; end if;

  contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
  if contexto is not null then
    perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,'RESUMO_USO_PACOTE',
      new.ocorrencia_id::text||':'||new.contrato_item_id::text,new.ocorrido_em,
      contexto||jsonb_build_object('atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id));
  end if;
  return null;
exception when others then
  raise log 'Mensageria falhou na captura de crédito. SQLSTATE %',sqlstate;
  return null;
end;
$function$;
revoke all on function mensageria_interna.whatsapp_capturar_uso_credito() from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_registrar_consentimento(p_empresa uuid, p_unidade uuid, p_cliente text, p_permitido boolean, p_origem text, p_referencia text, p_obtido_em timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '3s'
AS $function$
declare telefone text; dest uuid; operador uuid:=auth.uid(); v_agora timestamptz:=clock_timestamp();
begin
 if operador is null or not mensageria_interna.whatsapp_administrar(p_empresa,p_unidade) then
   raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
 end if;
 if p_permitido is null or p_origem is null or p_origem not in ('whatsapp','presencial','contrato','formulario')
    or p_referencia is null or length(btrim(p_referencia)) not between 5 and 250
    or p_obtido_em is null or p_obtido_em>v_agora then
   raise exception using errcode='22023',message='EVIDENCIA_OBRIGATORIA';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('whatsapp:consentimento:'||p_empresa::text,0));
 select mensageria_interna.whatsapp_normalizar_br(c.whatsapp) into strict telefone
   from public.clientes c where c.id=p_cliente for update;
 if exists(select 1 from mensageria_interna.clientes_unidades where cliente_id=p_cliente and (empresa_id,unidade_id)<>(p_empresa,p_unidade))
   or (not exists(select 1 from mensageria_interna.clientes_unidades where cliente_id=p_cliente and (empresa_id,unidade_id)=(p_empresa,p_unidade))
       and (select count(*) from mensageria_interna.unidades)<>1) then
   raise exception using errcode='42501',message='CLIENTE_FORA_DA_UNIDADE';
 end if;
 if p_permitido and telefone is null then raise exception using errcode='22023',message='TELEFONE_INVALIDO'; end if;
 if exists(select 1 from mensageria_interna.whatsapp_consentimentos where cliente_id=p_cliente and obtido_em>p_obtido_em) then
   raise exception using errcode='22023',message='EVIDENCIA_ANTERIOR_A_ULTIMA_DECISAO';
 end if;
 if p_permitido then
   insert into mensageria_interna.clientes_unidades(cliente_id,empresa_id,unidade_id) values(p_cliente,p_empresa,p_unidade)
     on conflict(cliente_id) do nothing;
   insert into public.mensageria_destinatarios(cliente_id,telefone,ativo,consentimento)
     values(p_cliente,telefone,true,true)
     on conflict(cliente_id) do update set telefone=excluded.telefone,ativo=true,consentimento=true,updated_at=v_agora
     returning id into dest;
 else
   update public.mensageria_destinatarios d set ativo=false,consentimento=false,updated_at=v_agora
     where d.cliente_id=p_cliente returning d.id,d.telefone into dest,telefone;
   if not found then return jsonb_build_object('ok',true,'autorizado',false,'estado','sem_destinatario'); end if;
 end if;
 insert into mensageria_interna.whatsapp_consentimentos
   (empresa_id,unidade_id,cliente_id,destinatario_id,telefone_hash,permitido,origem,referencia,obtido_em,operador_id)
 values(p_empresa,p_unidade,p_cliente,dest,encode(sha256(convert_to(telefone,'UTF8')),'hex'),p_permitido,p_origem,btrim(p_referencia),p_obtido_em,operador);
 return jsonb_build_object('ok',true,'autorizado',p_permitido,'final',right(telefone,4));
end
$function$;
revoke all on function mensageria_interna.whatsapp_registrar_consentimento(uuid,uuid,text,boolean,text,text,timestamp with time zone) from public,anon,authenticated,service_role;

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
$function$;
revoke all on function mensageria_interna.whatsapp_admin_automacoes(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;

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
  if p_evento not in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO') then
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
$function$;
revoke all on function mensageria_interna.whatsapp_ativar_modelo_verificado(uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role;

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
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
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
revoke all on function mensageria_interna.whatsapp_modelos_meta_gravar(uuid,uuid,text,text,uuid,uuid,text,text) from public,anon,authenticated,service_role;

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
      and d.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO');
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
revoke all on function mensageria_interna.whatsapp_modelos_meta_leitura(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;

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
      and q.evento_codigo in ('COMPROVANTE_AGENDAMENTO','COMPROVANTE_AGENDAMENTO_TAXIDOG','RESUMO_USO_PACOTE','AGENDAMENTO_REMARCADO','AGENDAMENTO_CANCELADO')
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
        and (e.evento_codigo='RESUMO_USO_PACOTE' and a.status='concluido'
          and exists(select 1 from public.contrato_creditos_contexto_044 x
            where x.atendimento_atual_id=a.id and x.ciclo_id::text=e.snapshot->>'ciclo_id'
              and x.servico_id=r.servico_banho_id and x.estado_comercial='consumido')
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
revoke all on function mensageria_interna.whatsapp_outbox_transicao(uuid,uuid,text,text,text,uuid,text) from public,anon,authenticated,service_role;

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
revoke all on function mensageria_interna.whatsapp_editor_producao(uuid,uuid,text,jsonb) from public,anon,authenticated,service_role;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_editor_unidades()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('empresa_id',u.empresa_id,'unidade_id',u.unidade_id,'nome',u.nome) order by u.nome,u.unidade_id),'[]'::jsonb)
 from mensageria_interna.unidades u
 where auth.uid() is not null and mensageria_interna.whatsapp_administrar(u.empresa_id,u.unidade_id)
$function$;
revoke all on function mensageria_interna.whatsapp_editor_unidades() from public,anon,authenticated,service_role;