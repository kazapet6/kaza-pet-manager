-- ROLLBACK do rascunho resumo_proximo_ciclo_20261209.sql. Não aplicar sem o "sim" do dono.
-- Volta a função de captura ao texto de antes ("A definir") e remove a função nova.
begin;

CREATE OR REPLACE FUNCTION mensageria_interna.whatsapp_capturar_uso_credito()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
declare escopo record; contexto jsonb;
begin
 if new.estado_novo is distinct from 'consumido' or new.estado_anterior is not distinct from new.estado_novo
   or new.atendimento_id is null then return null; end if;
 for escopo in
   select distinct u.empresa_id,u.unidade_id,r.servico_banho_id
   from public.contrato_ciclos ci join public.contratos k on k.id=ci.contrato_id
   join public.contrato_itens i on i.contrato_id=k.id and i.id=new.contrato_item_id
   join mensageria_interna.clientes_unidades u on u.cliente_id=k.cliente_id
   join mensageria_interna.whatsapp_regras_evento r using(empresa_id,unidade_id)
   where ci.id=new.ciclo_id and r.evento_codigo='RESUMO_USO_PACOTE' and r.servico_banho_id=i.servico_id
     and r.lote_ativo_desde is not null and new.ocorrido_em>=r.lote_ativo_desde
 loop
   contexto:=mensageria_interna.whatsapp_snapshot_uso_credito(new.ciclo_id,escopo.servico_banho_id,new.atendimento_id);
   if contexto is null then continue; end if;
   if mensageria_interna.whatsapp_registrar_ultimo_banho_validado(escopo.empresa_id,escopo.unidade_id,
     new.ciclo_id,escopo.servico_banho_id,new.atendimento_id,new.ocorrido_em) then continue; end if;
   -- O modelo de resumo vigente exige DATA_PROXIMO_BANHO. Não inventar data.
   contexto:=contexto||jsonb_build_object(
      'NOME_TUTOR',mensageria_interna.whatsapp_primeiro_nome(contexto->>'NOME_TUTOR'),
      'DATA_PROXIMO_BANHO',coalesce(nullif(contexto->>'DATA_PROXIMO_BANHO',''),
        case when (contexto->>'TOTAL_BANHOS_PACOTE')::integer=(contexto->>'BANHOS_UTILIZADOS')::integer
          then 'Não há outro banho neste ciclo' else 'A definir' end),
      'atendimento_id',new.atendimento_id,'ciclo_id',new.ciclo_id);
   perform mensageria_interna.whatsapp_registrar_evento(escopo.empresa_id,escopo.unidade_id,'RESUMO_USO_PACOTE',
     new.ocorrencia_id::text||':'||new.contrato_item_id::text,new.ocorrido_em,contexto);
 end loop;
 return null;
exception when others then raise log 'Mensageria falhou na captura de credito. SQLSTATE %',sqlstate; return null;
end;
$function$;

drop function if exists mensageria_interna.whatsapp_data_proximo_ciclo(uuid);

commit;
