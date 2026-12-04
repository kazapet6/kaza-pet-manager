-- F07B: senha administrativa dedicada, hash bcrypt e limitação de tentativas.
-- Nenhuma senha é criada pela instalação. Provisionamento/rotação fora da API,
-- por administrador autorizado, somente após homologação e aprovação.
create table financeiro_interno.credenciais_admin (
 escopo_id uuid not null references financeiro_interno.escopos(id),
 usuario_id uuid not null references auth.users(id),
 senha_hash text not null check(senha_hash ~ '^\$2[aby]\$12\$[./A-Za-z0-9]{53}$'),
 criado_em timestamptz not null default clock_timestamp(),
 primary key(escopo_id,usuario_id)
);
create table financeiro_interno.tentativas_admin (
 id uuid primary key default gen_random_uuid(), escopo_id uuid not null references financeiro_interno.escopos(id),
 usuario_id uuid not null references auth.users(id), sessao_id uuid not null,
 solicitacao_id uuid not null, sucesso boolean not null,
 registrado_em timestamptz not null default clock_timestamp(),
 foreign key(escopo_id,solicitacao_id) references financeiro_interno.solicitacoes_ajuste(escopo_id,id)
);
create index f07b_tentativas_idx on financeiro_interno.tentativas_admin(escopo_id,usuario_id,registrado_em desc) where not sucesso;
alter table financeiro_interno.credenciais_admin enable row level security;
alter table financeiro_interno.tentativas_admin enable row level security;
create trigger imutavel before update or delete on financeiro_interno.tentativas_admin
 for each row execute function financeiro_interno.negar_mutacao();
alter table financeiro_interno.provas_admin_f07 add column sessao_id uuid;

-- Sessão atual precisa existir no Auth, não basta o JWT ainda não expirado.
create function financeiro_interno.sessao_admin_f07b(p_usuario uuid)
returns uuid language plpgsql stable security definer set search_path='' as $$
declare sid uuid;
begin
 if coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
 raise exception using errcode='42501',message='FINANCEIRO_SESSAO_ADMIN_INVALIDA'; end if;
 sid:=(auth.jwt()->>'session_id')::uuid;
 if not exists(select 1 from auth.sessions x where x.id=sid and x.user_id=p_usuario and (x.not_after is null or x.not_after>statement_timestamp()))
 then raise exception using errcode='42501',message='FINANCEIRO_SESSAO_ADMIN_INVALIDA'; end if;
 return sid;
end
$$;

-- Entrada privada. Nunca gravar senha em auditoria, intenção, tentativa ou retorno.
-- Falha de senha retorna JSON (não RAISE), para preservar o contador na transação
-- PostgREST. Limite por usuário/escopo, independente de nova sessão.
-- Prova nasce e é consumida na mesma transação, não é entregue ao navegador.
create function financeiro_interno.autorizar_ajuste_f07b(p_solicitacao uuid,p_senha text)
returns jsonb language plpgsql security definer set search_path='' set lock_timeout='3s' as $$
declare s uuid; u uuid; sid uuid; h text; ok boolean:=false; prova uuid; r jsonb; e financeiro_interno.execucoes_ajuste%rowtype;
begin
 select escopo_id into s from financeiro_interno.corte_comercial where singleton;
 if s is null then raise exception using errcode='55000',message='FINANCEIRO_INATIVO'; end if;
 u:=financeiro_interno.exigir_permissao(s,'ajustes.aprovar');
 sid:=financeiro_interno.sessao_admin_f07b(u);
 perform id from financeiro_interno.escopos where id=s for update;
 u:=financeiro_interno.exigir_permissao(s,'ajustes.aprovar');
 sid:=financeiro_interno.sessao_admin_f07b(u);
 if not exists(select 1 from financeiro_interno.solicitacoes_ajuste where escopo_id=s and id=p_solicitacao) then
 raise exception using errcode='22023',message='FINANCEIRO_AJUSTE_INEXISTENTE'; end if;
 if (select count(*) from financeiro_interno.tentativas_admin where escopo_id=s and usuario_id=u and not sucesso
     and registrado_em>clock_timestamp()-interval '15 minutes')>=5
 then return jsonb_build_object('status','bloqueado','codigo','FINANCEIRO_LIMITE_TENTATIVAS'); end if;
 select senha_hash into h from financeiro_interno.credenciais_admin where escopo_id=s and usuario_id=u;
 if h is null then return jsonb_build_object('status','bloqueado','codigo','FINANCEIRO_CREDENCIAL_NAO_CONFIGURADA'); end if;
 -- bcrypt trunca acima de 72 bytes: rejeitar em vez de aceitar prefixo.
 if p_senha is not null and octet_length(p_senha) between 8 and 72 then
  ok:=extensions.crypt(p_senha,h)=h;
 end if;
 insert into financeiro_interno.tentativas_admin(escopo_id,usuario_id,sessao_id,solicitacao_id,sucesso)
 values(s,u,sid,p_solicitacao,coalesce(ok,false));
 if not coalesce(ok,false) then return jsonb_build_object('status','negado','codigo','FINANCEIRO_SENHA_INVALIDA'); end if;
 select * into e from financeiro_interno.execucoes_ajuste where escopo_id=s and solicitacao_id=p_solicitacao;
 if found then
  return jsonb_build_object('status','executado','id',p_solicitacao,'reutilizado',true,'lancamento',e.lancamento_id);
 end if;
 -- Bloco de exceção separado preserva tentativa bem-sucedida mesmo se a
 -- operação financeira não for mais elegível. Nunca devolver SQLERRM.
 begin
  prova:=gen_random_uuid();
  insert into financeiro_interno.provas_admin_f07(id,escopo_id,solicitacao_id,aprovador_id,verificada_em,expira_em,sessao_id)
   values(prova,s,p_solicitacao,u,clock_timestamp(),clock_timestamp()+interval '2 minutes',sid);
  r:=financeiro_interno.executar_ajuste_f07(s,p_solicitacao,prova);
  return r||jsonb_build_object('status','executado');
 exception when invalid_parameter_value or object_not_in_prerequisite_state or unique_violation or check_violation or insufficient_privilege then
  return jsonb_build_object('status','revisao','codigo','FINANCEIRO_AJUSTE_NAO_ELEGIVEL');
 end;
end
$$;

-- Fachada autenticada com permissão explícita. A senha deverá ser enviada
-- somente via TLS, corpo POST; nunca em URL, analytics ou logs de aplicação.
-- Teste operacional de logs e configuração de autenticação ainda obrigatório.
create function public.financeiro_autorizar_ajuste_f07b(p_solicitacao uuid,p_senha text)
returns jsonb language sql security invoker set search_path='' as $$
 select financeiro_interno.autorizar_ajuste_f07b(p_solicitacao,p_senha)
$$;
revoke all on financeiro_interno.credenciais_admin,financeiro_interno.tentativas_admin from public,anon,authenticated,service_role;
revoke all on function financeiro_interno.sessao_admin_f07b(uuid),financeiro_interno.autorizar_ajuste_f07b(uuid,text),public.financeiro_autorizar_ajuste_f07b(uuid,text) from public,anon,authenticated,service_role;
grant execute on function financeiro_interno.autorizar_ajuste_f07b(uuid,text),public.financeiro_autorizar_ajuste_f07b(uuid,text) to authenticated;
