-- ============================================================================
-- ENSAIO do item 4 (somente HML, sempre desfeito): pulo livre 061.
-- Rode DEPOIS de pular_livre_061_20261219.sql (sem begin/commit) na MESMA execucao. Termina em RAISE EXCEPTION: nada e gravado.
-- Prova: pulo de 1 e de 2 semanas movendo o ciclo inteiro, limite de 2 por ciclo (PULO_LIMITE com motivo, para todos),
-- mesma semana recusada (e remarcacao), semana anterior recusada, idempotencia, credito intacto, pulos contados.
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
 ctx:=public.planejar_pulo_dia_escolhido_061(p_at,p_op,p_ini,p_auto,p_data,p_hor);
 if ctx->>'status'<>'planejado' then return ctx; end if;
 select jsonb_agg(pg_temp.plano((x->>'atendimentoId')::uuid,(x->>'dataNova')::date,(x->>'horarioNovo')::time) order by (x->>'ordem')::int) into planos from jsonb_array_elements(ctx->'alvos') x;
 return public.confirmar_pulo_dia_escolhido_061(p_at,p_op,p_ini,p_chave,'Ensaio HML',p_auto,p_data,p_hor,ctx,planos);
end $f$;


do $ensaio$
declare
 ciclo constant uuid:='ab4c3931-ccda-4458-98e1-3694a3a391c4';
 op uuid; res text[]:='{}'; at1 uuid; ini1 timestamptz; r jsonb; r2 jsonb; ch uuid:=gen_random_uuid(); ch2 uuid:=gen_random_uuid();
 s0 text; s1 text; s2 text; c0 text; c1 text; n0 int; n1 int; d1 date;
begin
 select id into op from auth.users where raw_app_meta_data->>'role'='internal' limit 1;
 update public.contrato_ciclos set modalidade_transporte_pretendida='sem_transporte', taxidog_ciclo_id_pretendido=null, horario_pretendido='13:30' where id=ciclo;
 select (array_agg(atendimento_id order by ordem))[1] into at1 from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo;
 update public.grupos_agendamento g set modalidade='normal', janela_transporte_id=null, taxidog_ciclo_id=null, taxidog_ciclo_nome_snapshot=null, taxidog_ciclo_ordem_snapshot=null, taxidog_coleta_inicio_snapshot=null, taxidog_coleta_fim_snapshot=null, taxidog_conclusao_limite_snapshot=null,
   horario_chegada_comprometido=(select a.inicio_operacional_planejado from public.atendimentos a where a.grupo_agendamento_id=g.id limit 1)
   where g.id in (select grupo_agendamento_id from public.atendimentos where id in (select atendimento_id from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo));
 update public.atendimentos set transporte=false, janela_transporte_id=null where id in (select atendimento_id from public.contrato_ciclo_ocorrencias where ciclo_id=ciclo);
 select inicio_operacional_planejado into ini1 from public.atendimentos where id=at1;
 select ga.data_operacional into d1 from public.atendimentos a join public.grupos_agendamento ga on ga.id=a.grupo_agendamento_id where a.id=at1;
 s0:=pg_temp.snap(ciclo); c0:=pg_temp.creditos(ciclo);
 select coalesce(sum(coalesce((detalhes->>'pulos')::int,1)),0) into n0 from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text;
 res:=res||('INICIAL '||s0||' pulos='||n0);
 -- A) mesma semana e semana anterior recusadas
 r:=public.planejar_pulo_dia_escolhido_061(at1,op,ini1,false,d1,'09:00');
 if r->>'codigo'<>'PULO_DATA_INVALIDA' then raise exception 'A: mesma semana deveria recusar: %',r; end if;
 r:=public.planejar_pulo_dia_escolhido_061(at1,op,ini1,false,d1-7,'09:00');
 if r->>'codigo'<>'PULO_DATA_INVALIDA' then raise exception 'A2: semana anterior deveria recusar: %',r; end if;
 -- B) pulo de 2 semanas: tudo anda; usa 2 pulos
 r:=pg_temp.pular(at1,op,ini1,ch,false,d1+14,'09:00');
 if r->>'status'<>'atualizado' and r->>'status'<>'remarcado' then raise exception 'B: %',r; end if;
 s1:=pg_temp.snap(ciclo);
 select coalesce(sum(coalesce((detalhes->>'pulos')::int,1)),0) into n1 from public.contrato_eventos where tipo='banho_pulado' and detalhes->>'cicloId'=ciclo::text;
 if n1<>n0+2 then raise exception 'B: pulos deveriam subir 2 (antes %, depois %)',n0,n1; end if;
 if pg_temp.creditos(ciclo)<>c0 then raise exception 'B: credito mudou'; end if;
 if s1 like '%DIVERGE%' then raise exception 'B: data da ocorrencia divergiu: %',s1; end if;
 res:=res||('B 2 semanas '||s1);
 -- C) repeticao com a mesma chave nao move de novo
 r2:=pg_temp.pular(at1,op,ini1,ch,false,d1+14,'09:00');
 if pg_temp.snap(ciclo)<>s1 then raise exception 'C: repeticao moveu de novo'; end if;
 -- D) limite: ja usou 2, qualquer outro pulo e bloqueado para todos (inclusive administrador)
 select inicio_operacional_planejado into ini1 from public.atendimentos where id=at1;
 select ga.data_operacional into d1 from public.atendimentos a join public.grupos_agendamento ga on ga.id=a.grupo_agendamento_id where a.id=at1;
 r:=public.planejar_pulo_dia_escolhido_061(at1,op,ini1,true,d1+7,'09:00');
 if r->>'codigo'<>'PULO_LIMITE' then raise exception 'D: deveria bloquear pelo limite: %',r; end if;
 if r->>'mensagem' not like 'Bloqueado: passa do limite de pulos do ciclo%' then raise exception 'D: motivo: %',r->>'mensagem'; end if;
 res:=res||('D '||(r->>'mensagem'));
 raise exception 'ENSAIO_OK: %', array_to_string(res,' || ');
end $ensaio$;
