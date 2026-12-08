
create or replace function mensageria_interna.whatsapp_referencia_atendimento(p_atendimento uuid)
returns timestamptz
language sql stable security definer set search_path=''
as $$
 select case
   when g.modalidade='normal' then g.horario_chegada_comprometido
   when g.modalidade='taxidog'
     and g.data_operacional is not null
     and g.taxidog_coleta_inicio_snapshot is not null
     and g.taxidog_coleta_fim_snapshot is not null
     and g.taxidog_coleta_inicio_snapshot < g.taxidog_coleta_fim_snapshot
   then (g.data_operacional + g.taxidog_coleta_inicio_snapshot) at time zone 'America/Sao_Paulo'
 end
 from public.atendimentos a
 join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
 where a.id=p_atendimento
$$;

create or replace function mensageria_interna.whatsapp_rotulo_horario_atendimento(p_atendimento uuid)
returns text
language sql stable security definer set search_path=''
as $$
 select case when g.modalidade='taxidog'
   then 'entre '||regexp_replace(to_char(g.taxidog_coleta_inicio_snapshot,'HH24"h"MI'),'h00$','h')
        ||' e '||regexp_replace(to_char(g.taxidog_coleta_fim_snapshot,'HH24"h"MI'),'h00$','h')||' (busca)'
   else to_char(g.horario_chegada_comprometido at time zone 'America/Sao_Paulo','HH24:MI')
 end
 from public.atendimentos a join public.grupos_agendamento g on g.id=a.grupo_agendamento_id
 where a.id=p_atendimento
$$;

do $patch$
declare f text;
begin
  -- A geração do evento precisa aceitar TaxiDog e registrar a referência de busca.
  f:=pg_get_functiondef('mensageria_interna.enfileirar_confirmacao_agendamento(uuid,uuid,uuid)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido, a.pet_id','mensageria_interna.whatsapp_referencia_atendimento(a.id), a.pet_id');
  f:=replace(f,'and g.modalidade=''normal''','and (g.modalidade=''normal'' or (g.modalidade=''taxidog'' and mensageria_interna.whatsapp_referencia_atendimento(a.id) is not null))');
  execute f;

  -- O produtor encontra e agenda eventos de ambas as modalidades.
  f:=pg_get_functiondef('mensageria_interna.whatsapp_comercial_preparar(uuid,uuid,text,text)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido>clock_timestamp()','mensageria_interna.whatsapp_referencia_atendimento(a.id)>clock_timestamp()');
  f:=replace(f,'and g.modalidade=''normal''','and (g.modalidade=''normal'' or (g.modalidade=''taxidog'' and mensageria_interna.whatsapp_referencia_atendimento(a.id) is not null))');
  f:=replace(f,'g.horario_chegada_comprometido) is not null','mensageria_interna.whatsapp_referencia_atendimento(a.id)) is not null');
  execute f;

  -- Convite guarda a janela de busca como referência, sem alterar o horário operacional do atendimento.
  f:=pg_get_functiondef('public.mensageria_preparar_convite_producao(uuid,uuid,text,text,text)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido is distinct from cv.chegada_snapshot','mensageria_interna.whatsapp_referencia_atendimento(at.id) is distinct from cv.chegada_snapshot');
  f:=replace(f,'g.horario_chegada_comprometido','mensageria_interna.whatsapp_referencia_atendimento(a.id)');
  f:=replace(f,'and g.modalidade=''normal''','and (g.modalidade=''normal'' or (g.modalidade=''taxidog'' and mensageria_interna.whatsapp_referencia_atendimento(a.id) is not null))');
  f:=replace(f,'to_char(mensageria_interna.whatsapp_referencia_atendimento(a.id) at time zone ''America/Sao_Paulo'',''HH24:MI'')','mensageria_interna.whatsapp_rotulo_horario_atendimento(a.id)');
  execute f;

  -- Token do convite: revalida a referência de coleta atual.
  f:=pg_get_functiondef('public.mensageria_tokens_convite_producao(uuid,uuid,uuid)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido=cv.chegada_snapshot','mensageria_interna.whatsapp_referencia_atendimento(a.id)=cv.chegada_snapshot');
  execute f;

  -- Reserva e revalidação devem aceitar o mesmo snapshot de referência.
  f:=pg_get_functiondef('public.mensageria_comercial_reservar(uuid,uuid,text,text)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido=cv.chegada_snapshot','mensageria_interna.whatsapp_referencia_atendimento(a.id)=cv.chegada_snapshot');
  execute f;

  f:=pg_get_functiondef('public.mensageria_comercial_revalidar(uuid,uuid,uuid,text,text)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido)<=clock_timestamp()','mensageria_interna.whatsapp_referencia_atendimento(a.id))<=clock_timestamp()');
  f:=replace(f,'whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),mensageria_interna.whatsapp_referencia_atendimento(a.id))','whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),mensageria_interna.whatsapp_referencia_atendimento(a.id))');
  execute f;

  -- O clique só pode confirmar antes do início da janela de busca, não apenas antes do banho.
  f:=pg_get_functiondef('public.mensageria_processar_cliques_producao(uuid,uuid,text,text,uuid)'::regprocedure);
  f:=replace(f,'g.horario_chegada_comprometido=convite.chegada_snapshot','mensageria_interna.whatsapp_referencia_atendimento(at.id)=convite.chegada_snapshot');
  f:=replace(f,'instante < convite.inicio_snapshot and r.ocorrido_at < convite.inicio_snapshot','instante < convite.chegada_snapshot and r.ocorrido_at < convite.chegada_snapshot');
  execute f;
end
$patch$;

revoke all on function mensageria_interna.whatsapp_referencia_atendimento(uuid),
  mensageria_interna.whatsapp_rotulo_horario_atendimento(uuid) from public,anon,authenticated;
grant execute on function mensageria_interna.whatsapp_referencia_atendimento(uuid),
  mensageria_interna.whatsapp_rotulo_horario_atendimento(uuid) to service_role;
