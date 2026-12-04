-- F04F: obrigação do ciclo nasce na mesma transação que a venda/renovação.
-- Somente quando a integridade comercial estiver explicitamente ativada.
-- Não importar ciclos antigos, nem reconhecer receita antes do consumo.
-- Worker sem sessão financeira ainda não habilitado: falha segura, não
-- fabricar ator ou simular JWT de administrador.
create function financeiro_interno.gerar_obrigacao_ciclo_f04f()
returns trigger language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; corte timestamptz; u uuid; o uuid;
begin
 select i.escopo_id,f.ativado_em into s,corte
 from financeiro_interno.integridade_comercial i join financeiro_interno.corte_comercial f using(escopo_id);
 if s is null then return new; end if;
 if new.created_at<corte then
 raise exception using errcode='55000',message='FINANCEIRO_CICLO_NOVO_ANTES_CORTE'; end if;
 u:=financeiro_interno.exigir_permissao(s,'receber.registrar');
 if new.criado_por is distinct from u then
 raise exception using errcode='42501',message='FINANCEIRO_ATOR_CICLO_INVALIDO'; end if;
 if new.situacao_financeira<>'pendente' or new.estado not in ('reservado','requer_revisao','em_andamento') then
 raise exception using errcode='55000',message='FINANCEIRO_CICLO_NOVO_ESTADO_INVALIDO'; end if;
 o:=financeiro_interno.obrigacao_ciclo_f04(s,new.id);
 if o is null then raise exception using errcode='55000',message='FINANCEIRO_CICLO_SEM_OBRIGACAO_INTEGRADA'; end if;
 return new;
end
$$;
create trigger financeiro_f04f_obrigacao_ciclo after insert on public.contrato_ciclos
 for each row execute function financeiro_interno.gerar_obrigacao_ciclo_f04f();
revoke all on function financeiro_interno.gerar_obrigacao_ciclo_f04f() from public,anon,authenticated,service_role;
