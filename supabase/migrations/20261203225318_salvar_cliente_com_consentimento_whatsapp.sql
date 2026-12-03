begin;
set local lock_timeout = '3s';

create function public.salvar_cliente_com_consentimento_whatsapp(
  p_cliente jsonb, p_id text, p_empresa uuid, p_unidade uuid,
  p_origem text, p_referencia text, p_obtido_em timestamptz
) returns public.clientes
language plpgsql security invoker set search_path = '' set lock_timeout = '3s'
as $$
declare
  v_cliente public.clientes%rowtype;
  v_resultado jsonb;
begin
  if auth.uid() is null or not coalesce(public.mensageria_editor_unidades_producao() @>
    jsonb_build_array(jsonb_build_object('empresa_id',p_empresa,'unidade_id',p_unidade)),false) then
    raise exception using errcode='42501',message='UNIDADE_NAO_AUTORIZADA';
  end if;
  if p_origem is null or p_origem not in ('whatsapp','presencial','contrato','formulario')
    or p_referencia is null or length(btrim(p_referencia)) not between 5 and 250
    or p_obtido_em is null or p_obtido_em > clock_timestamp() then
    raise exception using errcode='22023',message='EVIDENCIA_OBRIGATORIA';
  end if;
  if coalesce(btrim(p_cliente->>'nome'),'')='' or coalesce(btrim(p_cliente->>'whatsapp'),'')='' then
    raise exception using errcode='22023',message='CADASTRO_INCOMPLETO';
  end if;
  -- Mesma ordem de locks do registro de consentimentos existente.
  perform pg_advisory_xact_lock(hashtextextended('whatsapp:consentimento:'||p_empresa::text,0));
  if p_id is null then
    insert into public.clientes(nome,whatsapp,endereco,bairro,cidade,observacoes,autorizar_whatsapp_compartilhado)
    values(btrim(p_cliente->>'nome'),btrim(p_cliente->>'whatsapp'),coalesce(p_cliente->>'endereco',''),
      coalesce(p_cliente->>'bairro',''),coalesce(p_cliente->>'cidade',''),coalesce(p_cliente->>'observacoes',''),
      coalesce((p_cliente->>'autorizar_whatsapp_compartilhado')::boolean,false))
    returning * into strict v_cliente;
  else
    update public.clientes set nome=btrim(p_cliente->>'nome'),whatsapp=btrim(p_cliente->>'whatsapp'),
      endereco=coalesce(p_cliente->>'endereco',''),bairro=coalesce(p_cliente->>'bairro',''),
      cidade=coalesce(p_cliente->>'cidade',''),observacoes=coalesce(p_cliente->>'observacoes',''),
      autorizar_whatsapp_compartilhado=coalesce((p_cliente->>'autorizar_whatsapp_compartilhado')::boolean,false)
    where id=p_id returning * into strict v_cliente;
  end if;
  -- Reutiliza a validação de unidade, telefone coincidente e trilha auditável.
  v_resultado:=public.mensageria_admin_automacoes(p_empresa,p_unidade,'consentimento',
    jsonb_build_object('cliente',v_cliente.id,'permitido',true,'origem',p_origem,
      'referencia',btrim(p_referencia),'obtido_em',p_obtido_em));
  if not coalesce((v_resultado->>'ok')::boolean,false) or not coalesce((v_resultado->>'autorizado')::boolean,false) then
    raise exception using errcode='22023',message='CONSENTIMENTO_NAO_REGISTRADO';
  end if;
  return v_cliente;
end;
$$;
revoke all on function public.salvar_cliente_com_consentimento_whatsapp(jsonb,text,uuid,uuid,text,text,timestamptz) from public,anon,service_role;
grant execute on function public.salvar_cliente_com_consentimento_whatsapp(jsonb,text,uuid,uuid,text,text,timestamptz) to authenticated;
commit;
