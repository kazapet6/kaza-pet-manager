do $patch$ declare f text; begin
 f:=pg_get_functiondef('public.mensageria_comercial_reservar(uuid,uuid,text,text)'::regprocedure);
 f:=replace(f,'g.horario_chegada_comprometido','mensageria_interna.whatsapp_referencia_atendimento(a.id)');
 execute f;
end $patch$;
