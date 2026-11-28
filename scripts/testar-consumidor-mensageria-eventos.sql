\set ON_ERROR_STOP on
\i /tmp/agenda.sql
alter table public.clientes add column whatsapp text;
alter table public.servicos add column nome text,add column ativo boolean default true;
create table public.pets(id text primary key,cliente_id text,nome text);
create table public.mensageria_destinatarios(id uuid primary key default gen_random_uuid(),cliente_id text,telefone text,
  consentimento boolean,ativo boolean);
create table public.mensageria_webhooks_meta(id uuid primary key,assinatura_validada_at timestamptz,payload jsonb);
create table public.mensageria_webhook_itens_meta(webhook_id uuid,tipo text,ocorrido_at timestamptz,
  mensagem_externa_id text,status_meta text);
create table mensageria_interna.whatsapp_editor_rascunhos(id uuid primary key,empresa_id uuid,unidade_id uuid,
  evento_codigo text,versao int,texto text);
create table mensageria_interna.whatsapp_editor_publicacoes(rascunho_id uuid primary key);
create table mensageria_interna.whatsapp_consentimentos(id uuid primary key default gen_random_uuid(),cliente_id text,
  empresa_id uuid,unidade_id uuid,permitido boolean,telefone_hash text,destinatario_id uuid,registrado_em timestamptz);
create schema auth;
create function auth.uid() returns uuid language sql as $$select nullif(current_setting('outbox.teste_operador',true),'')::uuid$$;
create function mensageria_interna.whatsapp_administrar(uuid,uuid)
returns boolean language sql as $$select auth.uid() is not null and $1='10000000-0000-0000-0000-000000000011' and $2='10000000-0000-0000-0000-000000000021'$$;
create function mensageria_interna.whatsapp_normalizar_br(text)
returns text language sql as $$select case when $1 ~ '^[+]55[0-9]{11}$' then $1 end$$;
create function mensageria_interna.whatsapp_destinatario_comercial_ok(uuid,uuid,uuid,timestamptz)
returns boolean language sql as $$select exists(select 1 from public.mensageria_destinatarios d
  join public.clientes c on c.id=d.cliente_id where d.id=$3 and d.ativo and d.consentimento and d.telefone=c.whatsapp)$$;
create function mensageria_interna.whatsapp_registrar_consentimento(uuid,uuid,text,boolean,text,text,timestamptz)
returns jsonb language sql as $$
  with gravados as (update public.mensageria_destinatarios set consentimento=$4 where cliente_id=$3 returning 1)
  select jsonb_build_object('ok',exists(select from gravados))
$$;
grant usage on schema mensageria_interna to authenticated,service_role;

\i /tmp/consumidor.sql
\i /tmp/admin.sql

do $$
declare
  emp uuid:='10000000-0000-0000-0000-000000000011'; uni uuid:='10000000-0000-0000-0000-000000000021';
  pet text:='pet_consumidor'; cliente text:='tutor_consumidor'; evento text:='COMPROVANTE_AGENDAMENTO';
  grupo uuid:=gen_random_uuid(); atendimento uuid:=gen_random_uuid(); modelo uuid:=gen_random_uuid();
  momento timestamptz:=clock_timestamp(); reserva uuid; anterior uuid; recibo uuid:=gen_random_uuid();
  wamid text:='wamid.sintetico_aceito'; r jsonb; payload jsonb;
  pedido jsonb:='{"evento":"COMPROVANTE_AGENDAMENTO","versao":1,"meta_template_id":"123456","meta_nome":"comprovante_teste","meta_idioma":"pt_BR","janela_inicio":"00:00","janela_fim":"23:59:59.999999"}';
begin
  insert into mensageria_interna.empresas values(emp,'Empresa sintética');
  insert into mensageria_interna.unidades values(emp,uni);
  insert into mensageria_interna.clientes_unidades values(cliente,emp,uni),('telefone_ruim',emp,uni),('duplicado',emp,uni);
  insert into public.clientes values(cliente,'Tutor sintético','+5511900000000'),('telefone_ruim','Outro','000'),
    ('duplicado','Duplicado','+5511900000000');
  insert into public.pets values(pet,cliente,'Pet sintético');
  insert into public.mensageria_destinatarios(cliente_id,telefone,consentimento,ativo) values(cliente,'+5511900000000',true,true);
  insert into public.mensageria_variaveis_catalogo(codigo,label,contextos) values('NOME_TUTOR','Tutor',array['agenda']);
  insert into mensageria_interna.whatsapp_editor_rascunhos values(modelo,emp,uni,evento,1,'Olá, {{NOME_TUTOR}}');
  insert into mensageria_interna.whatsapp_editor_publicacoes values(modelo);
  if has_function_privilege('anon','public.mensageria_admin_automacoes(uuid,uuid,text,jsonb)','execute')
    or has_function_privilege('authenticated','public.mensageria_outbox_transicao(uuid,uuid,text,text,text,uuid,text)','execute')
  then raise exception 'PRIVILEGIO_INDEVIDO'; end if;
  set local role authenticated;
  begin
    perform public.mensageria_admin_automacoes(emp,uni,'salvar',pedido);
    raise exception 'SEM_USUARIO_PERMITIDO';
  exception when insufficient_privilege then null;
  end;
  perform set_config('outbox.teste_operador','10000000-0000-0000-0000-000000000001',true);
  r:=public.mensageria_admin_automacoes(emp,uni,'salvar',pedido);
  if r->>'corpo' is distinct from 'Olá, {{1}}' or r->'tags' is distinct from '["NOME_TUTOR"]'::jsonb or r->>'ativo'<>'false'
  then raise exception 'MAPEAMENTO_INVALIDO'; end if;
  r:=public.mensageria_admin_automacoes(emp,uni,'clientes','{}');
  if not r @> '[{"id":"duplicado","estado":"telefone_coincidente"},{"id":"telefone_ruim","estado":"telefone_invalido"}]'::jsonb
  then raise exception 'REVISAO_TELEFONICA_INVALIDA'; end if;
  begin
    perform public.mensageria_admin_automacoes(emp,uni,'consentimento',
      '{"cliente":"duplicado","permitido":true}');
    raise exception 'COLISAO_DE_TELEFONE_PERMITIDA';
  exception when invalid_parameter_value then null;
  end;
  reset role;

  set constraints all immediate;
  insert into public.grupos_agendamento values(grupo,'normal',current_date+1,momento+interval '1 day',null,null,cliente,gen_random_uuid());
  insert into public.atendimentos values(atendimento,pet,'agendado','Pet',grupo,momento+interval '1 day');
  if exists(select 1 from mensageria_interna.whatsapp_outbox_eventos where empresa_id=emp)
  then raise exception 'RASCUNHO_ATIVOU_FILA'; end if;
  update mensageria_interna.whatsapp_regras_evento set lote_ativo_desde=momento-interval '1 sec',validada_em=momento-interval '2 sec'
    where empresa_id=emp and evento_codigo=evento;
  perform mensageria_interna.whatsapp_registrar_evento(emp,uni,evento,atendimento::text,momento,
    jsonb_build_object('atendimento_id',atendimento,'grupo_id',grupo));
  set local role service_role;
  reserva:=(public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar')->>'reserva')::uuid;
  if reserva is null or public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar') is not null
  then raise exception 'RESERVA_NAO_EXCLUSIVA'; end if;
  r:=public.mensageria_outbox_transicao(emp,uni,'123456','234567','preparar',reserva);
  if r->'snapshot'->>'NOME_TUTOR' is distinct from 'Tutor sintético' then raise exception 'SNAPSHOT_INVALIDO'; end if;
  reset role;
  -- Recuperação anterior ao POST permite uma nova reserva.
  update mensageria_interna.whatsapp_outbox_eventos set reserva_ate=momento-interval '1 sec' where empresa_id=emp;
  perform public.mensageria_outbox_transicao(emp,uni,'123456','234567','recuperar');
  anterior:=reserva;
  reserva:=(public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar')->>'reserva')::uuid;
  if reserva is null or reserva=anterior then raise exception 'RESERVA_NAO_RECUPERADA'; end if;
  r:=public.mensageria_outbox_transicao(emp,uni,'123456','234567','preparar',reserva);
  if public.mensageria_outbox_transicao(emp,uni,'123456','234567','autorizar',reserva,'configuracao-alterada') is not null
  then raise exception 'PROVA_NAO_VERIFICADA'; end if;
  perform public.mensageria_outbox_transicao(emp,uni,'123456','234567','autorizar',reserva,r->>'prova');
  perform public.mensageria_outbox_transicao(emp,uni,'123456','234567','incerta',reserva);
  if public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar') is not null
  then raise exception 'INCERTA_REENFILEIRADA'; end if;
  payload:=jsonb_build_object('entry',jsonb_build_array(jsonb_build_object('id','123456','changes',jsonb_build_array(
    jsonb_build_object('value',jsonb_build_object('metadata',jsonb_build_object('phone_number_id','234567'),
    'statuses',jsonb_build_array(jsonb_build_object('id',wamid,'status','delivered','recipient_id','5511900000000',
    'biz_opaque_callback_data','kaza-evento:'||reserva::text))))))));
  insert into public.mensageria_webhooks_meta values(recibo,null,payload);
  insert into public.mensageria_webhook_itens_meta values(recibo,'status',clock_timestamp(),wamid,'delivered');
  if public.mensageria_outbox_transicao(emp,uni,'123456','234567','reconciliar') is distinct from '0'::jsonb
  then raise exception 'RECIBO_SEM_ASSINATURA_ACEITO'; end if;
  update public.mensageria_webhooks_meta set assinatura_validada_at=clock_timestamp() where id=recibo;
  if public.mensageria_outbox_transicao(emp,uni,'123456','234567','reconciliar') is distinct from '1'::jsonb
  then raise exception 'RECIBO_VALIDO_NAO_RECONCILIADO'; end if;
  if not exists(select 1 from mensageria_interna.whatsapp_outbox_eventos where empresa_id=emp and estado='entregue')
  then raise exception 'ENTREGA_NAO_REGISTRADA'; end if;

  perform mensageria_interna.whatsapp_registrar_evento(emp,uni,evento,'revogacao',momento,
    jsonb_build_object('atendimento_id',atendimento,'grupo_id',grupo));
  reserva:=(public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar')->>'reserva')::uuid;
  r:=public.mensageria_outbox_transicao(emp,uni,'123456','234567','preparar',reserva);
  update public.mensageria_destinatarios set consentimento=false where cliente_id=cliente;
  if public.mensageria_outbox_transicao(emp,uni,'123456','234567','autorizar',reserva,r->>'prova') is not null
  then raise exception 'CONSENTIMENTO_REVOGADO_ACEITO'; end if;
  update public.mensageria_destinatarios set consentimento=true where cliente_id=cliente;
  perform mensageria_interna.whatsapp_registrar_evento(emp,uni,evento,'limite',momento,
    jsonb_build_object('atendimento_id',atendimento,'grupo_id',grupo));
  reserva:=(public.mensageria_outbox_transicao(emp,uni,'123456','234567','reservar')->>'reserva')::uuid;
  r:=public.mensageria_outbox_transicao(emp,uni,'123456','234567','preparar',reserva);
  perform public.mensageria_outbox_transicao(emp,uni,'123456','234567','autorizar',reserva,r->>'prova');
  perform public.mensageria_outbox_transicao(emp,uni,'123456','234567','limitada',reserva);
  if not exists(select 1 from mensageria_interna.whatsapp_outbox_eventos e where e.empresa_id=emp
    and e.ocorrencia='limite' and e.estado='pendente' and e.disponivel_em>clock_timestamp()+interval '1 minute')
  then raise exception 'SEM_BACKOFF'; end if;
  perform mensageria_interna.whatsapp_registrar_evento(emp,uni,evento,'concorrencia',momento,
    jsonb_build_object('atendimento_id',atendimento,'grupo_id',grupo));
  raise notice 'PASS: escopo, rascunho desativado, mapeamento, revisão de telefone, reserva, recuperação, consentimento e recibo assinado';
end $$;
