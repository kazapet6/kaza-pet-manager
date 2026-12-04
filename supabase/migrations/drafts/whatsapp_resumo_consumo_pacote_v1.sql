-- KAZA PET MANAGER — produtor transacional do resumo de consumo
-- NÃO aplicar em produção antes da homologação do worker, templates e política de envio.
-- O evento nasce somente quando um crédito efetivamente muda para consumido.
CREATE OR REPLACE FUNCTION public.kaza_emitir_resumo_consumo_pacote_v1()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_contrato public.contratos%ROWTYPE;
BEGIN
  IF NEW.tipo <> 'atendimento_concluido'
     OR NEW.estado_novo IS DISTINCT FROM 'consumido'
     OR NEW.estado_anterior IS NOT DISTINCT FROM 'consumido' THEN
    RETURN NEW;
  END IF;

  SELECT c.* INTO v_contrato
    FROM public.contrato_ciclos cc
    JOIN public.contratos c ON c.id = cc.contrato_id
   WHERE cc.id = NEW.ciclo_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Ciclo sem contrato para evento de crédito %', NEW.id;
  END IF;

  INSERT INTO public.mensageria_eventos
    (evento_codigo, chave_ocorrencia, cliente_id, pet_id,
     atendimento_id, contrato_id, contexto)
  VALUES
    ('RESUMO_USO_PACOTE', 'credito_consumido:' || NEW.id::text,
     v_contrato.cliente_id, v_contrato.pet_id, NEW.atendimento_id,
     v_contrato.id,
     jsonb_build_object('origem','contrato_credito_eventos',
       'credito_evento_id',NEW.id,'ciclo_id',NEW.ciclo_id,
       'contrato_item_id',NEW.contrato_item_id,
       'ocorrido_em',NEW.ocorrido_em))
  ON CONFLICT (evento_codigo, chave_ocorrencia) DO NOTHING;
  RETURN NEW;
END;
$$;

-- Trigger de inserção transacional. A função é invocada no contexto da
-- operação autorizada que concluiu o atendimento.
DROP TRIGGER IF EXISTS trg_kaza_resumo_consumo_pacote_v1
  ON public.contrato_credito_eventos;
CREATE TRIGGER trg_kaza_resumo_consumo_pacote_v1
AFTER INSERT ON public.contrato_credito_eventos
FOR EACH ROW EXECUTE FUNCTION public.kaza_emitir_resumo_consumo_pacote_v1();

-- O evento fica no catálogo reservado/não conectável até o consumidor
-- e o modelo Meta estarem homologados. Não altera flags de envio.
