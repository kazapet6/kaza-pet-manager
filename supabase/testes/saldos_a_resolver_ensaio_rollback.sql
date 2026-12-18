-- ENSAIO (HML) do item 5: cria um saldo de mentira, lista, resolve, confere idempotencia e desfaz tudo (rollback por excecao final).
do $t$
declare op uuid; at_ uuid; ch uuid := gen_random_uuid(); r jsonb; total0 numeric; log text := '';
begin
  select id into op from auth.users where raw_app_meta_data->>'role' = 'internal' limit 1;
  select id into at_ from public.atendimentos limit 1;
  if op is null or at_ is null then raise exception 'ENSAIO sem usuario/atendimento'; end if;
  select (public.financeiro_saldos_a_resolver()->>'total')::numeric into total0;
  insert into public.atendimento_remarcacao_mudancas_060(chave_idempotencia, atendimento_id, mudou_transporte, mudou_servicos, antes, depois, valor_antes, valor_depois, total_recebido, saldo_a_devolver, origem)
  values (ch, at_, false, true, '{}', '{}', 100, 60, 100, 40, 'troca_servico');
  r := public.financeiro_saldos_a_resolver();
  if (r->>'total')::numeric <> total0 + 40 or not exists (select 1 from jsonb_array_elements(r->'itens') i where i->>'id' = ch::text and (i->>'saldo')::numeric = 40) then raise exception 'FALHA A: lista %', r; end if;
  log := log || 'A ok (lista e total); ';
  r := public.financeiro_saldo_resolver(op, ch, 'xx');
  if r->>'codigo' <> 'OBSERVACAO_OBRIGATORIA' then raise exception 'FALHA B: %', r; end if;
  r := public.financeiro_saldo_resolver(op, ch, 'Devolvido em dinheiro no balcao');
  if r->>'status' <> 'resolvido' or (r->>'reutilizado')::boolean then raise exception 'FALHA C: %', r; end if;
  r := public.financeiro_saldo_resolver(op, ch, 'Devolvido em dinheiro no balcao');
  if not (r->>'reutilizado')::boolean then raise exception 'FALHA D idempotencia: %', r; end if;
  if (public.financeiro_saldos_a_resolver()->>'total')::numeric <> total0 then raise exception 'FALHA E: total apos resolver'; end if;
  r := public.financeiro_saldo_resolver(gen_random_uuid(), ch, 'abc');
  if r->>'codigo' <> 'DADOS_INVALIDOS' then raise exception 'FALHA F operador invalido: %', r; end if;
  log := log || 'B-F ok (observacao, resolver, idempotencia, total, operador invalido); ';
  raise exception 'ENSAIO_OK: %', log;
end $t$;
