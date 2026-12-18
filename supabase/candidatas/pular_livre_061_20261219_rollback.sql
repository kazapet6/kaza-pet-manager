-- ROLLBACK do item 4 (banco). So remove as funcoes novas; a 060 e os eventos existentes ficam como estao.
begin;
drop function if exists public.confirmar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,uuid,text,boolean,date,time,jsonb,jsonb);
drop function if exists public.planejar_pulo_dia_escolhido_061(uuid,uuid,timestamptz,boolean,date,time);
commit;
