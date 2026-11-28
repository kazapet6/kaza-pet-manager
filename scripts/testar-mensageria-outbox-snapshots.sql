\set ON_ERROR_STOP on
create role anon;
create role authenticated;
create role service_role;
create schema mensageria_interna;
create table mensageria_interna.unidades(empresa_id uuid,unidade_id uuid,primary key(empresa_id,unidade_id));
create table mensageria_interna.clientes_unidades(cliente_id text primary key,empresa_id uuid,unidade_id uuid);
create table public.mensageria_eventos_catalogo(codigo text primary key,label text,contexto text,status text,conectavel boolean,descricao text);
create table public.contrato_creditos_contexto_044(ocorrencia_id uuid,contrato_item_id uuid,ciclo_id uuid,
  estado_comercial text,atendimento_atual_id uuid,status_atendimento text,data_atual date,horario_atual text);
create table public.contrato_ciclos(id uuid primary key,contrato_id uuid,situacao_financeira text,data_ancora_pretendida date);
create table public.contratos(id uuid primary key,cliente_id text,pet_id text,pet_nome_snapshot text,pacote_nome_snapshot text,
  valor_pacote_calculado_snapshot numeric,valor_contratado numeric);
create table public.atendimentos(id uuid primary key,pet_id text,status text,pet_nome_snapshot text,
  grupo_agendamento_id uuid,inicio_operacional_planejado timestamptz,created_at timestamptz default now(),updated_at timestamptz default now());
create table public.grupos_agendamento(id uuid primary key,modalidade text,data_operacional date,
  horario_chegada_comprometido timestamptz,taxidog_coleta_inicio_snapshot time,taxidog_coleta_fim_snapshot time,
  cliente_id text,chave_idempotencia uuid);
create table public.contrato_credito_eventos(id uuid primary key default gen_random_uuid(),ocorrencia_id uuid,contrato_item_id uuid,
  ciclo_id uuid,atendimento_id uuid,estado_anterior text,estado_novo text,ocorrido_em timestamptz);

\i /tmp/eventos.sql

do $$
declare
  empresa uuid:=gen_random_uuid(); unidade uuid:=gen_random_uuid(); grupo uuid:=gen_random_uuid(); novo_grupo uuid:=gen_random_uuid();
  contrato uuid:=gen_random_uuid(); ciclo uuid:=gen_random_uuid(); item uuid:=gen_random_uuid();
  realizado uuid:=gen_random_uuid(); futuro uuid:=gen_random_uuid(); ocorrencia uuid:=gen_random_uuid();
  agora timestamptz:=clock_timestamp(); snapshot jsonb;
begin
  insert into mensageria_interna.unidades values(empresa,unidade);
  insert into mensageria_interna.clientes_unidades values('cliente_sintetico',empresa,unidade);
  insert into mensageria_eventos_catalogo(codigo) values
    ('RESUMO_USO_PACOTE'),('AGENDAMENTO_REMARCADO'),('AGENDAMENTO_CANCELADO');
  insert into contratos values(contrato,'cliente_sintetico','pet_sintetico','Pet sintético','Pacote semanal',100,95);
  insert into contrato_ciclos values(ciclo,contrato,'pago',current_date);
  insert into grupos_agendamento values
    (grupo,'taxidog',date '2026-12-01',null,'09:00','10:00','cliente_sintetico',gen_random_uuid()),
    (novo_grupo,'taxidog',date '2026-12-08',null,'13:00','14:00','cliente_sintetico',gen_random_uuid());
  insert into atendimentos values(realizado,'pet_sintetico','concluido','Pet sintético',grupo,'2026-12-01 14:00-03');
  insert into atendimentos values(futuro,'pet_sintetico','agendado','Pet sintético',grupo,'2026-12-08 14:00-03');
  insert into contrato_creditos_contexto_044 values
    (ocorrencia,item,ciclo,'consumido',realizado,'concluido',current_date,'14:00'),
    (gen_random_uuid(),item,ciclo,'reservado',futuro,'agendado',current_date+7,'14:00'),
    (gen_random_uuid(),item,ciclo,'perdido',null,null,null,null);
  snapshot:=mensageria_interna.whatsapp_snapshot_uso_credito(ciclo,item,realizado);
  if snapshot->>'TOTAL_CREDITOS_SERVICO'<>'3' or snapshot->>'CREDITOS_SERVICO_UTILIZADOS'<>'1'
     or snapshot->>'SALDO_CREDITOS'<>'1' or snapshot->>'HORARIO_PROXIMO_SERVICO'<>'14:00'
     or mensageria_interna.whatsapp_snapshot_uso_credito(ciclo,item,futuro) is not null then
    raise exception 'CONTAGEM_DE_CREDITOS_INCORRETA';
  end if;
  snapshot:=mensageria_interna.whatsapp_snapshot_horarios_atendimento(realizado);
  if snapshot->>'HORARIO_COLETA'<>'09:00' or snapshot->>'HORARIO_ATENDIMENTO'<>'14:00'
    or snapshot->>'HORARIO_CHEGADA' is not null then raise exception 'HORARIOS_TAXIDOG_INCORRETOS'; end if;

  set constraints all immediate;
  insert into contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,ocorrido_em)
    values(ocorrencia,item,ciclo,realizado,'reservado','consumido',agora);
  if exists(select 1 from mensageria_interna.whatsapp_outbox_eventos) then raise exception 'REGRA_INATIVA_GEROU_EVENTO'; end if;

  insert into mensageria_interna.whatsapp_regras_evento values(empresa,unidade,'RESUMO_USO_PACOTE',agora-interval '1 second');
  insert into contrato_credito_eventos(ocorrencia_id,contrato_item_id,ciclo_id,atendimento_id,estado_anterior,estado_novo,ocorrido_em)
    values(ocorrencia,item,ciclo,realizado,'reservado','consumido',agora-interval '1 day'),
          (ocorrencia,item,ciclo,realizado,'disponivel','reservado',agora),
          (ocorrencia,item,ciclo,realizado,'reservado','consumido',agora),
          (ocorrencia,item,ciclo,realizado,'reservado','consumido',agora);
  if (select count(*) from mensageria_interna.whatsapp_outbox_eventos)<>1 then raise exception 'EVENTO_RETROATIVO_OU_DUPLICADO'; end if;
  insert into mensageria_interna.whatsapp_regras_evento values
    (empresa,unidade,'COMPROVANTE_AGENDAMENTO',agora-interval '1 second'),
    (empresa,unidade,'AGENDAMENTO_REMARCADO',agora-interval '1 second'),
    (empresa,unidade,'AGENDAMENTO_CANCELADO',agora-interval '1 second');
  insert into atendimentos values(gen_random_uuid(),'pet_sintetico','agendado','Pet sintético',grupo,'2026-12-01 14:00-03');
  update atendimentos set grupo_agendamento_id=novo_grupo,updated_at=clock_timestamp() where id=futuro;
  update atendimentos set status='cancelado',updated_at=clock_timestamp() where id=futuro;
  if (select count(*) from mensageria_interna.whatsapp_outbox_eventos)<>4
     or (select evento.snapshot->>'HORARIO_COLETA' from mensageria_interna.whatsapp_outbox_eventos evento
       where evento.evento_codigo='AGENDAMENTO_REMARCADO') is distinct from '13:00'
  then raise exception 'AGENDA_NAO_CAPTURADA'; end if;
  raise notice 'PASS: consumo, TaxiDog, regra inativa, corte temporal, deduplicação, agendamento, remarcação e cancelamento';
end $$;
