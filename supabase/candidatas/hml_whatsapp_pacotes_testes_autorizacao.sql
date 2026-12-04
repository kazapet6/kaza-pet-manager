-- HML only; transport is never called. All changes rolled back.
create function mensageria_interna.whatsapp_hml_testar_autorizacao_pacotes_20261204()
returns jsonb language plpgsql security invoker set search_path='' set lock_timeout='2s'
as $test$
declare
 r record; ev text; draft uuid; op uuid; dest uuid; evento_id uuid; reserva uuid;
 cfg jsonb; payload jsonb; autorizacao jsonb; prova text; snap jsonb;
 resultado jsonb:='[]'; corte timestamptz; numero_teste text:='+5531990000000'; n bigint;
begin
 if exists(select 1 from mensageria_interna.whatsapp_outbox_config)
 or exists(select 1 from mensageria_interna.whatsapp_regras_evento)
 or exists(select 1 from mensageria_interna.whatsapp_outbox_eventos)
 then raise exception 'HML nao esta vazio';end if;
 begin
  for ev in select unnest(array['RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE','PACOTE_ATIVADO','PACOTE_RENOVADO']) loop
   select ci.id ciclo_id,ci.numero,k.id contrato_id,k.cliente_id,k.pet_id,
    u.empresa_id,u.unidade_id,a.id atendimento_id,s.id servico_id
   into r
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.clientes cl on cl.id=k.cliente_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join public.contrato_ciclo_ocorrencias oc on oc.ciclo_id=ci.id
   join public.atendimentos a on a.id=oc.atendimento_id
   join public.grupos_agendamento g on g.id=a.grupo_agendamento_id and g.cliente_id=k.cliente_id
   join public.contrato_creditos_contexto_044 v on v.ciclo_id=ci.id and v.atendimento_atual_id=a.id
   join public.servicos s on s.id=v.servico_id and lower(s.nome)='banho'
   where cl.nome~*'(hml|teste|sint|homolog)' and a.pet_id=k.pet_id
    and ((ev in ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE') and a.status='concluido' and v.estado_comercial='consumido'
       and not exists(select 1 from public.contrato_creditos_contexto_044 x where x.ciclo_id=ci.id and x.servico_id=s.id and x.estado_comercial is distinct from 'consumido'))
     or (ev='PACOTE_ATIVADO' and ci.numero=1 and ci.estado='reservado' and oc.estado='materializada')
     or (ev='PACOTE_RENOVADO' and ci.numero>1 and ci.estado='em_andamento' and oc.estado='materializada'))
   order by ci.id,a.id limit 1;
   if not found then raise exception 'Fixture ausente: %',ev;end if;
   select usuario_id into op from mensageria_interna.acessos_unidades where (empresa_id,unidade_id)=(r.empresa_id,r.unidade_id) limit 1;
   if op is null then raise exception 'Fixture operador ausente';end if;
   select d.id into dest from public.mensageria_destinatarios d where d.cliente_id=r.cliente_id limit 1;
   if dest is null then raise exception 'Fixture destinatario ausente';end if;
   -- Number is synthetic and never submitted to a transport.
   numero_teste:=case when ev in ('RESUMO_USO_PACOTE','ULTIMO_BANHO_PACOTE') then '+5531990000000' when ev='PACOTE_ATIVADO' then '+5531990000001' else '+5531990000002' end;
   update public.clientes set whatsapp=numero_teste,autorizar_whatsapp_compartilhado=true where id=r.cliente_id;
   update public.mensageria_destinatarios set telefone=numero_teste,ativo=true,consentimento=true where id=dest;
   corte:=clock_timestamp()-interval '1 minute';
   insert into mensageria_interna.whatsapp_comercial_config(empresa_id,unidade_id,ativo,inicio_operacao,cliente_teste,teste_expira_em)
   values(r.empresa_id,r.unidade_id,true,corte,r.cliente_id,clock_timestamp()+interval '5 minutes')
   on conflict(empresa_id,unidade_id) do update set cliente_teste=excluded.cliente_teste;
   insert into mensageria_interna.whatsapp_outbox_config(empresa_id,unidade_id,modo,cliente_teste,inicio_em,expira_em)
   values(r.empresa_id,r.unidade_id,'piloto',r.cliente_id,corte,clock_timestamp()+interval '5 minutes')
   on conflict(empresa_id,unidade_id) do update set cliente_teste=excluded.cliente_teste;
   insert into mensageria_interna.whatsapp_consentimentos(empresa_id,unidade_id,cliente_id,destinatario_id,telefone_hash,permitido,origem,referencia,obtido_em,registrado_em,operador_id)
   values(r.empresa_id,r.unidade_id,r.cliente_id,dest,encode(sha256(convert_to(numero_teste,'UTF8')),'hex'),true,'presencial','HML TESTE SEM TRANSPORTE',corte,corte,op);
   insert into mensageria_interna.whatsapp_editor_rascunhos(empresa_id,unidade_id,evento_codigo,nome,versao,texto,operador_id)
   values(r.empresa_id,r.unidade_id,ev,'HML sem transporte',1,'Olá, {{NOME_TUTOR}}! Atendimento de {{NOME_PET}}.',op) returning id into draft;
   insert into mensageria_interna.whatsapp_editor_publicacoes(rascunho_id,operador_id) values(draft,op);
   insert into mensageria_interna.whatsapp_regras_evento(empresa_id,unidade_id,evento_codigo,servico_banho_id,lote_ativo_desde,validada_em,janela_inicio,janela_fim,modelo_rascunho_id,meta_template_id,meta_nome,meta_idioma,meta_corpo,tags_parametros)
   values(r.empresa_id,r.unidade_id,ev,r.servico_id,corte,corte,'00:00','23:59:59',draft,'12345','hml_sem_transporte','pt_BR','Olá, {{1}}! Atendimento de {{2}}.',array['NOME_TUTOR','NOME_PET']);
   if ev in ('PACOTE_ATIVADO','PACOTE_RENOVADO') then
    update public.contrato_ciclos set estado='em_andamento',situacao_financeira='pago' where id=r.ciclo_id;
   end if;
   snap:=jsonb_build_object('atendimento_id',r.atendimento_id,'ciclo_id',r.ciclo_id,'contrato_id',r.contrato_id,'NOME_TUTOR','Teste','NOME_PET','Pet teste');
   evento_id:=mensageria_interna.whatsapp_registrar_evento(r.empresa_id,r.unidade_id,ev,'hml-autorizacao:'||ev,clock_timestamp(),snap);
   if evento_id is null then raise exception 'Nao registrou %',ev;end if;
   cfg:=mensageria_interna.whatsapp_outbox_transicao(r.empresa_id,r.unidade_id,'12345','67890','reservar',null,null);
   reserva:=(cfg->>'reserva')::uuid;
   payload:=mensageria_interna.whatsapp_outbox_transicao(r.empresa_id,r.unidade_id,'12345','67890','preparar',reserva,null);
   resultado:=resultado||jsonb_build_array(jsonb_build_object('evento',ev,'caso','preparacao','passou',payload is not null and payload->>'prova' is not null));
   prova:=payload->>'prova';
   autorizacao:=mensageria_interna.whatsapp_outbox_transicao(r.empresa_id,r.unidade_id,'12345','67890','autorizar',reserva,repeat('0',64));
   resultado:=resultado||jsonb_build_array(jsonb_build_object('evento',ev,'caso','prova_invalida','passou',autorizacao is null));
   autorizacao:=mensageria_interna.whatsapp_outbox_transicao(r.empresa_id,r.unidade_id,'12345','67890','autorizar',reserva,prova);
   resultado:=resultado||jsonb_build_array(jsonb_build_object('evento',ev,'caso','autorizacao','passou',autorizacao is not null and exists(select 1 from mensageria_interna.whatsapp_outbox_eventos where whatsapp_outbox_eventos.id=evento_id and estado='despachando')));
   perform mensageria_interna.whatsapp_outbox_transicao(r.empresa_id,r.unidade_id,'12345','67890','incerta',reserva,null);
   resultado:=resultado||jsonb_build_array(jsonb_build_object('evento',ev,'caso','sem_reenvio_incerto','passou',exists(select 1 from mensageria_interna.whatsapp_outbox_eventos q where q.id=evento_id and q.estado='incerta')));
  end loop;
  raise exception using errcode='P0420',message='rollback HML';
 exception when sqlstate 'P0420' then null;
 end;
 return jsonb_build_object('casos',resultado,'total',jsonb_array_length(resultado),'passaram',(select count(*) from jsonb_array_elements(resultado) x where x->>'passou'='true'),'fila',(select count(*) from mensageria_interna.whatsapp_outbox_eventos),'regras',(select count(*) from mensageria_interna.whatsapp_regras_evento));
end;
$test$;
revoke all on function mensageria_interna.whatsapp_hml_testar_autorizacao_pacotes_20261204() from public,anon,authenticated,service_role;