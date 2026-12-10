-- ============================================================================
-- ENSAIO (somente HML, sempre desfeito): rode DEPOIS do texto de pular_banho_dia_escolhido_20261210.sql
-- (sem o begin/commit) na MESMA execução. Tudo termina em RAISE EXCEPTION, então nada é gravado.
-- Usa dados fictícios do HML. Como o motor de disponibilidade roda na Edge Function, aqui os planos são
-- sintéticos (copiam as etapas/recursos existentes deslocando as datas); o que se prova é a regra do banco:
-- datas, tudo-ou-nada, idempotência, limite de 2 pulos, crédito intacto, histórico e regra do Remarcar.
-- ============================================================================
create or replace function pg_temp.plano(p_at uuid, p_data date, p_hor time) returns jsonb language plpgsql as $f$
declare a public.atendimentos%rowtype; g public.grupos_agendamento%rowtype; novo timestamptz; delta interval; resp uuid; r jsonb;
begin
 select * into a from public.atendimentos where id=p_at;
 select * into g from public.grupos_agendamento where id=a.grupo_agendamento_id;
 select coalesce(c.funcionario_responsavel_padrao_id,a.funcionario_responsavel_id) into resp
   from public.contrato_ciclo_ocorrencias o join public.contrato_ciclos c on c.id=o.ciclo_id where o.atendimento_id=p_at;
 resp:=coalesce(resp,a.funcionario_responsavel_id);
 novo:=(p_data::timestamp+p_hor) at time zone 'America/Sao_Paulo';
 delta:=novo-a.inicio_operacional_planejado;
 with e as (select x.*, gen_random_uuid() nid from public.atendimento_etapas x where x.atendimento_id=p_at),
  q as (select x.*, gen_random_uuid() nid, e.nid etapa_nid from public.atendimento_etapa_equipamentos x join e on e.id=x.atendimento_etapa_id)
 select jsonb_build_object(
  'atendimentoId',a.id,'grupoAgendamentoIdEsperado',a.grupo_agendamento_id,'statusEsperado',a.status,
  'inicioOperacionalEsperado',a.inicio_operacional_planejado,'funcionarioResponsavelIdEsperado',a.funcionario_responsavel_id,
  'funcionarioResponsavelId',resp,'chaveIdempotencia',gen_random_uuid(),'hashRequisicao',repeat('a',64),
  'configuracaoVersao',(select versao from public.agenda_versao_configuracao where id),
  'grupo',jsonb_build_object('dataOperacional',p_data,'horarioChegadaComprometido',g.horario_chegada_comprometido+delta,'retiradaPrevista',g.retirada_prevista+delta,
     'taxidogCicloId',null,'taxidogCicloNomeSnapshot',null,'taxidogCicloOrdemSnapshot',null,'taxidogColetaInicioSnapshot',null,'taxidogColetaFimSnapshot',null,'taxidogConclusaoLimiteSnapshot',null),
  'atendimento',jsonb_build_object('inicioOperacionalPlanejado',novo,'conclusaoOperacionalPrevista',a.conclusao_operacional_prevista+delta),
  'horarioConfirmado',(extract(hour from p_hor)*60+extract(minute from p_hor))::int,'conclusaoPrevista',0,'planoMotor',jsonb_build_object('ensaio',true),
  'etapas',coalesce((select jsonb_agg(jsonb_build_object('id',nid,'servico_etapa_id',servico_etapa_id,'inicio_planejado',inicio_planejado+delta,'fim_planejado',fim_planejado+delta,'atendimento_servico_id',atendimento_servico_id,'nome_snapshot',nome_snapshot,'ordem_snapshot',ordem_snapshot,'duracao_minutos_snapshot',duracao_minutos_snapshot,'recursos_snapshot',recursos_snapshot)) from e),'[]'::jsonb),
  'contribuicoes',coalesce((select jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'atendimento_etapa_id',e.nid,'atendimento_servico_id',x.atendimento_servico_id,'servico_etapa_origem_id',x.servico_etapa_origem_id,'ordem',x.ordem,'etapa_nome_snapshot',x.etapa_nome_snapshot,'duracao_base_snapshot',x.duracao_base_snapshot,'duracao_calculada_snapshot',x.duracao_calculada_snapshot,'recursos_snapshot',x.recursos_snapshot,'habilitacoes_snapshot',x.habilitacoes_snapshot)) from public.atendimento_etapa_contribuicoes x join e on e.id=x.atendimento_etapa_id),'[]'::jsonb),
  'funcionarios',coalesce((select jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'atendimento_etapa_id',e.nid,'funcionario_id',x.funcionario_id,'inicio_planejado',x.inicio_planejado+delta,'fim_planejado',x.fim_planejado+delta)) from public.atendimento_etapa_funcionarios x join e on e.id=x.atendimento_etapa_id),'[]'::jsonb),
  'equipamentos',coalesce((select jsonb_agg(jsonb_build_object('id',nid,'atendimento_etapa_id',etapa_nid,'equipamento_unidade_id',equipamento_unidade_id,'inicio_planejado',inicio_planejado+delta,'fim_planejado',fim_planejado+delta)) from q),'[]'::jsonb),
  'supervisoes',coalesce((select jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'atendimento_etapa_equipamento_id',q.nid,'funcionario_id',s.funcionario_id,'inicio',s.inicio+delta,'fim',s.fim+delta)) from public.atendimento_etapa_equipamento_supervisoes s join q on q.id=s.atendimento_etapa_equipamento_id),'[]'::jsonb),
  'esperas',coalesce((select jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'etapa_anterior_id',e1.nid,'etapa_seguinte_id',e2.nid,'inicio',x.inicio+delta,'fim',x.fim+delta,'motivo',x.motivo)) from public.atendimento_esperas x left join e e1 on e1.id=x.etapa_anterior_id left join e e2 on e2.id=x.etapa_seguinte_id where x.atendimento_id=p_at),'[]'::jsonb)
 ) into r;
 return r;
end $f$;

create or replace function pg_temp.snap(p_ciclo uuid) returns text language sql as $f$
 select string_agg(o.ordem||'='||to_char(ga.data_operacional,'YYYY-MM-DD')||' '||to_char(o.horario_apresentado,'HH24:MI')||' ['||a.status||']'||case when o.data_operacional=ga.data_operacional then '' else ' DIVERGE' end, ' | ' order by o.ordem)
 from public.contrato_ciclo_ocorrencias o join public.atendimentos a on a.id=o.atendimento_id join public.grupos_agendamento ga on ga.id=a.grupo_agendamento_id where o.ciclo_id=p_ciclo
$f$;
create or replace function pg_temp.creditos(p_ciclo uuid) returns text language sql as $f$
 select md5(coalesce(string_agg(u.ocorrencia_id::text||u.contrato_item_id::text||u.estado_comercial, ',' order by u.ocorrencia_id::text,u.contrato_item_id::text,u.estado_comercial),''))||'/vinc='||(select count(*) from public.contrato_credito_vinculos_044 where ciclo_id=p_ciclo)
 from public.contrato_ciclo_ocorrencia_itens u join public.contrato_ciclo_ocorrencias o on o.id=u.ocorrencia_id where o.ciclo_id=p_ciclo
$f$;
create or replace function pg_temp.pular(p_at uuid, p_op uuid, p_ini timestamptz, p_chave uuid, p_auto boolean, p_data date, p_hor time) returns jsonb language plpgsql as $f$
declare ctx jsonb; planos jsonb;
begin
 ctx:=public.planejar_pulo_dia_escolhido_060(p_at,p_op,p_ini,p_auto,p_data,p_hor);
 if ctx->>'status'<>'planejado' then return ctx; end if;
 select jsonb_agg(pg_temp.plano((x->>'atendimentoId')::uuid,(x->>'dataNova')::date,(x->>'horarioNovo')::time) order by (x->>'ordem')::int) into planos from jsonb_array_elements(ctx->'alvos') x;
 return public.confirmar_pulo_dia_escolhido_060(p_at,p_op,p_ini,p_chave,'Ensaio HML',p_auto,p_data,p_hor,ctx,planos);
end $f$;

do $ensaio$
declare
 ciclo constant uuid:='ab4c3931-ccda-4458-98e1-3694a3a391c4';   -- semanal, terca, 4 banhos (12/01, 19/01, 26/01, 02/02/2027)
 ciclo_adm constant uuid:='387df5e6-422e-495d-a170-c9af68a5e978'; -- ciclo que ja tem 3+ pulos
 op uuid; res text[]:='{}'; at1 uuid; at2 uuid; at3 uuid; at4 uuid; ini1 timestamptz; ini2 timestamptz; ini3 timestamptz; r jsonb; r2 jsonb; ch uuid:=gen_random_uuid();
 s0 text; s1 text; c0 text; c1 text; nrem int; nsil int; nev0 int; nev1 int; adm uuid; iniadm timestamptz; dtadm date; ctx jsonb; planos jsonb; fn uuid; ini_b timestamptz; fim_b timestamptz; etb uuid; av uuid;
begin
 select id into op from auth.users where raw_app_meta_data->>'role'='internal' and raw_app_meta_data->'creditos_admin'='true'::jsonb limit 1;
 update public.contrato_ciclos set modalidade_transporte_pretendida='sem_transporte', taxidog_ciclo_id_pretendido=null, horario_pretendido='13:30' where id=ciclo;
 select (array_agg(atendimento_id order by ordem))[1],(array_agg(atendimento_id order by ordem))[2],(array_agg(atendimento_id order by ordem))[3],(array_agg(atendimento_id order by ordem))[4]
   into at1,at2,at3,at4 from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo;
 -- Fixture sem transporte: os grupos do ciclo deixam de ser TaxiDog (so nesta transacao).
 update public.grupos_agendamento g set modalidade='normal', janela_transporte_id=null, taxidog_ciclo_id=null, taxidog_ciclo_nome_snapshot=null, taxidog_ciclo_ordem_snapshot=null, taxidog_coleta_inicio_snapshot=null, taxidog_coleta_fim_snapshot=null, taxidog_conclusao_limite_snapshot=null,
   horario_chegada_comprometido=(select a.inicio_operacional_planejado from public.atendimentos a where a.grupo_agendamento_id=g.id limit 1)
   where g.id in (select grupo_agendamento_id from public.atendimentos where id in (at1,at2,at3,at4));
 update public.atendimentos set transporte=false, janela_transporte_id=null where id in (at1,at2,at3,at4);
 select inicio_operacional_planejado into ini1 from public.atendimentos where id=at1;
 select inicio_operacional_planejado into ini2 from public.atendimentos where id=at2;
 select inicio_operacional_planejado into ini3 from public.atendimentos where id=at3;
 s0:=pg_temp.snap(ciclo); c0:=pg_temp.creditos(ciclo);
 res:=res||('INICIAL  '||s0);

 -- 1) Exemplo semanal + 9) credito intacto + 10) so uma ocorrencia com resposta 'remarcado' (mensagem unica) + historico
 begin
  select count(*) into nev0 from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text;
  r:=pg_temp.pular(at1,op,ini1,ch,false,'2027-01-22','10:00');
  s1:=pg_temp.snap(ciclo); c1:=pg_temp.creditos(ciclo);
  select count(*) filter (where resposta->>'status'='remarcado'), count(*) filter (where resposta->>'status'='remarcado_pulo') into nrem,nsil from public.atendimento_remarcacoes where atendimento_id in (at1,at2,at3,at4);
  select count(*) into nev1 from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text;
  res:=res||('T1 semanal   resposta='||(r->>'status')||' pulosUsados='||(r->>'pulosUsados')||' dataFinal='||(r->>'dataFinal')||E'\n     '||s1);
  res:=res||('T1 esperado  '||case when s1='1=2027-01-22 10:00 [agendado] | 2=2027-01-26 13:30 [agendado] | 3=2027-02-02 13:30 [agendado] | 4=2027-02-09 13:30 [agendado]' then 'OK datas' else 'FALHOU datas' end);
  res:=res||('T9 credito    '||case when c0=c1 then 'OK credito intacto ('||c1||')' else 'FALHOU credito mudou' end);
  res:=res||('T10 mensagem  respostas remarcado='||nrem||' (deve ser 1) remarcado_pulo='||nsil||' (deve ser 3) -> '||case when nrem=1 and nsil=3 then 'OK evento unico' else 'FALHOU' end);
  res:=res||('T1 historico  eventos banho_pulado +'||(nev1-nev0)||' -> '||case when nev1-nev0=1 then 'OK' else 'FALHOU' end);
  -- 2) repetir a mesma requisicao nao desloca de novo
  r2:=pg_temp.pular(at1,op,ini1,ch,false,'2027-01-22','10:00');
  res:=res||('T2 repetida   reutilizado='||coalesce(r2->>'reutilizado','?')||' datas '||case when pg_temp.snap(ciclo)=s1 then 'iguais OK' else 'MUDARAM FALHOU' end||' eventos='||(select count(*) from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text));
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T1/T2 ERRO '||sqlerrm); end if; end;
 res:=res||('     apos desfazer: '||case when pg_temp.snap(ciclo)=s0 then 'agenda voltou ao inicial OK' else 'NAO VOLTOU' end);

 -- 3) conflito: um recurso ocupado na ultima data => nada gravado e a mensagem cita a data
 begin
  -- o bloqueador e criado ANTES de planejar (qualquer mudanca de agenda depois do plano e recusada pela versao de ocupacao)
  select jsonb_agg(pg_temp.plano((x->>'atendimentoId')::uuid,(x->>'dataNova')::date,(x->>'horarioNovo')::time) order by (x->>'ordem')::int) into planos from jsonb_array_elements(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-22','10:00')->'alvos') x;
  select (f->>'funcionario_id')::uuid,(f->>'inicio_planejado')::timestamptz,(f->>'fim_planejado')::timestamptz into fn,ini_b,fim_b from jsonb_array_elements(planos) p, jsonb_array_elements(p->'funcionarios') f where p->>'atendimentoId'=at4::text limit 1;
  select e.id into etb from public.atendimento_etapas e where e.atendimento_id not in (at1,at2,at3,at4) limit 1;
  insert into public.atendimento_etapa_funcionarios(id,atendimento_etapa_id,funcionario_id,inicio_planejado,fim_planejado) values(gen_random_uuid(),etb,fn,ini_b,fim_b);
  ctx:=public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-22','10:00');
  select jsonb_agg(pg_temp.plano((x->>'atendimentoId')::uuid,(x->>'dataNova')::date,(x->>'horarioNovo')::time) order by (x->>'ordem')::int) into planos from jsonb_array_elements(ctx->'alvos') x;
  r:=public.confirmar_pulo_dia_escolhido_060(at1,op,ini1,gen_random_uuid(),'Ensaio HML',false,'2027-01-22','10:00',ctx,planos);
  res:=res||('T3 conflito   codigo='||coalesce(r->>'codigo','?')||' msg='||coalesce(r->>'mensagem','?')||' | agenda '||case when pg_temp.snap(ciclo)=s0 and pg_temp.creditos(ciclo)=c0 then 'intacta OK' else 'ALTERADA FALHOU' end||' eventos='||(select count(*) from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text));
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T3 ERRO '||sqlerrm); end if; end;

 -- 4) terceiro pulo exige administrador (ciclo com pulos anteriores); negado nao muda nada
 select o.atendimento_id,a.inicio_operacional_planejado, date_trunc('week',ga.data_operacional::timestamp)::date+7+3 into adm,iniadm,dtadm
   from public.contrato_ciclo_ocorrencias o join public.atendimentos a on a.id=o.atendimento_id join public.grupos_agendamento ga on ga.id=a.grupo_agendamento_id
   where o.ciclo_id=ciclo_adm and a.status in ('agendado','confirmado') order by o.ordem limit 1;
 begin
  r:=public.planejar_pulo_dia_escolhido_060(adm,op,iniadm,false,dtadm,'10:00');
  r2:=public.planejar_pulo_dia_escolhido_060(adm,op,iniadm,true,dtadm,'10:00');
  res:=res||('T4 admin      sem autorizacao='||coalesce(r->>'codigo','?')||' | com autorizacao='||coalesce(r2->>'status','?')||' (pulosUsados='||coalesce(r2->>'pulosUsados','?')||') | contador/eventos nao mudou='||(select count(*) from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo_adm::text));
  r:=public.confirmar_pulo_dia_escolhido_060(adm,op,iniadm,gen_random_uuid(),'Ensaio HML',false,dtadm,'10:00','{}'::jsonb,'[]'::jsonb);
  res:=res||('T4 confirmar sem autorizacao='||coalesce(r->>'codigo','?'));
 end;

 -- 5) datas fora da semana seguinte
 res:=res||('T5 datas      mesma semana(15/01)='||coalesce(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-15','10:00')->>'codigo','?')
   ||' | domingo da mesma semana(17/01)='||coalesce(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-17','10:00')->>'codigo','?')
   ||' | duas semanas(25/01)='||coalesce(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-25','10:00')->>'codigo','?')
   ||' | segunda seguinte(18/01)='||(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-18','10:00')->>'status')
   ||' | domingo seguinte(24/01)='||(public.planejar_pulo_dia_escolhido_060(at1,op,ini1,false,'2027-01-24','10:00')->>'status'));

 -- 6) ocorrencia intermediaria: as anteriores ficam intactas
 begin
  r:=pg_temp.pular(at3,op,ini3,gen_random_uuid(),false,'2027-02-03','11:00');
  s1:=pg_temp.snap(ciclo);
  res:=res||('T6 intermediaria resposta='||(r->>'status')||E'\n     '||s1);
  res:=res||('T6 esperado  '||case when s1='1=2027-01-12 13:30 [agendado] | 2=2027-01-19 13:30 [agendado] | 3=2027-02-03 11:00 [agendado] | 4=2027-02-09 13:30 [agendado]' then 'OK' else 'FALHOU' end);
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T6 ERRO '||sqlerrm); end if; end;

 -- 7) pular depois de remarcar (19/01 -> quarta 20/01): os seguintes voltam ao dia fixo da rotina
 begin
  r:=public.remarcar_atendimento_pulo_interno_059(pg_temp.plano(at2,'2027-01-20','13:30'));
  update public.contrato_ciclo_ocorrencias set data_operacional='2027-01-20' where atendimento_id=at2;
  r:=pg_temp.pular(at1,op,ini1,gen_random_uuid(),false,'2027-01-22','10:00');
  s1:=pg_temp.snap(ciclo);
  res:=res||('T7 apos remarcar resposta='||(r->>'status')||E'\n     '||s1);
  res:=res||('T7 esperado  '||case when s1='1=2027-01-22 10:00 [agendado] | 2=2027-01-26 13:30 [agendado] | 3=2027-02-02 13:30 [agendado] | 4=2027-02-09 13:30 [agendado]' then 'OK' else 'FALHOU' end);
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T7 ERRO '||sqlerrm); end if; end;

 -- 8) Remarcar de pacote: so na mesma semana civil; avulso sem restricao
 begin
  r:=public.remarcar_atendimento_transacional(pg_temp.plano(at1,'2027-01-19','13:30'));
  res:=res||('T8 remarcar pacote fora da semana (12/01->19/01): codigo='||coalesce(r->>'codigo','?'));
  r:=public.remarcar_atendimento_transacional(pg_temp.plano(at1,'2027-01-13','13:30'));
  res:=res||('T8 remarcar pacote mesma semana (12/01->13/01): status='||coalesce(r->>'status','?')||' codigo='||coalesce(r->>'codigo','?'));
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T8 ERRO '||sqlerrm); end if; end;
 select a.id into av from public.atendimentos a where a.status in ('agendado','confirmado') and a.transporte=false and exists(select 1 from public.atendimento_etapas e where e.atendimento_id=a.id) and exists(select 1 from public.grupos_agendamento g where g.id=a.grupo_agendamento_id and g.modalidade='normal') and not exists(select 1 from public.contrato_ciclo_ocorrencias o where o.atendimento_id=a.id) and not exists(select 1 from public.contrato_credito_vinculos_044 v where v.atendimento_id=a.id) limit 1;
 if av is null then res:=res||'T8 avulso: nenhum atendimento avulso agendado no HML para testar';
 else begin
  r:=public.remarcar_atendimento_transacional(pg_temp.plano(av,(select ga.data_operacional+21 from public.atendimentos a join public.grupos_agendamento ga on ga.id=a.grupo_agendamento_id where a.id=av),'10:00'));
  res:=res||('T8 remarcar AVULSO 3 semanas depois: status='||coalesce(r->>'status','?')||' codigo='||coalesce(r->>'codigo','?')||' (nao deve ser REMARCACAO_FORA_DA_SEMANA)');
  raise exception 'DESFAZER';
 exception when raise_exception then if sqlerrm<>'DESFAZER' then res:=res||('T8 avulso ERRO '||sqlerrm); end if; end; end if;

 raise exception E'RESULTADO DO ENSAIO\n%', array_to_string(res,E'\n');
end $ensaio$;
