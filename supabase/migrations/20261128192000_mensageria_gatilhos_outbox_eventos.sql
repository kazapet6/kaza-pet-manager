begin;
set local lock_timeout='2s';

create constraint trigger whatsapp_capturar_uso_credito
after insert on public.contrato_credito_eventos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_uso_credito();

create constraint trigger whatsapp_capturar_agenda
after insert or update on public.atendimentos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_agenda();

create constraint trigger whatsapp_capturar_confirmacao
after insert or update on public.atendimentos
deferrable initially deferred for each row execute function mensageria_interna.whatsapp_capturar_confirmacao();

commit;
