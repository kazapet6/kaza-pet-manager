
do $patch$
declare f text;
begin
 f:=pg_get_functiondef('mensageria_interna.enfileirar_confirmacao_agendamento(uuid,uuid,uuid)'::regprocedure);
 f:=replace(f,'mensageria_interna.whatsapp_referencia_atendimento(a.id), a.pet_id','mensageria_interna.whatsapp_referencia_atendimento(a.id) as horario_chegada_comprometido, a.pet_id');
 execute f;

 f:=pg_get_functiondef('public.mensageria_preparar_convite_producao(uuid,uuid,text,text,text)'::regprocedure);
 f:=replace(f,'select m.id, a.inicio_planejado, mensageria_interna.whatsapp_referencia_atendimento(a.id), c.nome tutor',
   'select m.id, a.inicio_planejado, mensageria_interna.whatsapp_referencia_atendimento(a.id) as horario_chegada_comprometido, mensageria_interna.whatsapp_rotulo_horario_atendimento(a.id) as hora_rotulo, c.nome tutor');
 f:=replace(f,'''hora'',to_char(r.horario_chegada_comprometido at time zone ''America/Sao_Paulo'',''HH24:MI'')',
   '''hora'',r.hora_rotulo');
 execute f;

 f:=pg_get_functiondef('public.mensageria_comercial_reservar(uuid,uuid,text,text)'::regprocedure);
 f:=replace(f,'whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),g.horario_chegada_comprometido)',
   'whatsapp_programar_confirmacao_comercial(mensageria_interna.whatsapp_origem_confirmacao(a.id,a.created_at),mensageria_interna.whatsapp_referencia_atendimento(a.id))');
 execute f;
end
$patch$;
