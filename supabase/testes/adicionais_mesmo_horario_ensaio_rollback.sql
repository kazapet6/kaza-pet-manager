-- ENSAIO do item 2 (somente HML, sempre desfeito): a remarcacao do banco aceita o MESMO dia e horario (usado pela secao Adicionais),
-- inclusive em atendimento de pacote, sem mexer em data, horario nem credito. Termina em RAISE EXCEPTION.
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


do $ensaio$
declare a record; r jsonb; antes timestamptz; depois timestamptz; res text[]:='{}'; plano jsonb; n int:=0;
begin
 for a in select at.id, at.inicio_operacional_planejado ini, ga.data_operacional d, (o.id is not null) pacote
          from public.atendimentos at join public.grupos_agendamento ga on ga.id=at.grupo_agendamento_id left join public.contrato_ciclo_ocorrencias o on o.atendimento_id=at.id
          where at.status in ('agendado','confirmado') and ga.modalidade='normal' order by (o.id is not null) desc, at.inicio_operacional_planejado limit 2 loop
  antes:=a.ini;
  plano:=pg_temp.plano(a.id, a.d, (a.ini at time zone 'America/Sao_Paulo')::time);
  r:=public.remarcar_atendimento_transacional(plano);
  if r->>'status'<>'remarcado' then raise exception 'mesmo horario recusado (pacote=%): %', a.pacote, r; end if;
  select inicio_operacional_planejado into depois from public.atendimentos where id=a.id;
  if depois<>antes then raise exception 'horario mudou (pacote=%)', a.pacote; end if;
  n:=n+1; res:=res||('mesmo horario aceito pacote='||a.pacote);
 end loop;
 if n=0 then raise exception 'sem atendimento para ensaiar'; end if;
 raise exception 'ENSAIO_OK: %', array_to_string(res,' || ');
end $ensaio$;
