-- HML APENAS. Sem dados e sem habilitar envios.
set local search_path=public, extensions;
set local lock_timeout='2s';
create table mensageria_interna.whatsapp_auditoria_central (
id bigint GENERATED ALWAYS AS IDENTITY NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, operador_id uuid NOT NULL, acao text NOT NULL, ocorrido_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_auditoria_central enable row level security;
revoke all on table mensageria_interna.whatsapp_auditoria_central from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_comercial_config (
empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, ativo boolean DEFAULT false NOT NULL, inicio_operacao timestamp with time zone, ultimo_request bigint, request_em timestamp with time zone, ultimo_tick timestamp with time zone, ticks bigint DEFAULT 0 NOT NULL, cliente_teste text, teste_expira_em timestamp with time zone
);
alter table mensageria_interna.whatsapp_comercial_config enable row level security;
revoke all on table mensageria_interna.whatsapp_comercial_config from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_consentimentos (
id uuid DEFAULT gen_random_uuid() NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, cliente_id text NOT NULL, destinatario_id uuid NOT NULL, telefone_hash text NOT NULL, permitido boolean NOT NULL, origem text NOT NULL, referencia text NOT NULL, obtido_em timestamp with time zone NOT NULL, registrado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL, operador_id uuid NOT NULL
);
alter table mensageria_interna.whatsapp_consentimentos enable row level security;
revoke all on table mensageria_interna.whatsapp_consentimentos from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_declaracoes_lote (
id uuid DEFAULT gen_random_uuid() NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, declarado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL, declaracao text NOT NULL, clientes_declarados integer NOT NULL, clientes_registrados integer NOT NULL
);
alter table mensageria_interna.whatsapp_declaracoes_lote enable row level security;
revoke all on table mensageria_interna.whatsapp_declaracoes_lote from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_editor_publicacoes (
rascunho_id uuid NOT NULL, operador_id uuid NOT NULL, publicada_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_editor_publicacoes enable row level security;
revoke all on table mensageria_interna.whatsapp_editor_publicacoes from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_editor_rascunhos (
id uuid DEFAULT gen_random_uuid() NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, evento_codigo text NOT NULL, nome text NOT NULL, versao integer NOT NULL, texto text NOT NULL, operador_id uuid NOT NULL, criado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_editor_rascunhos enable row level security;
revoke all on table mensageria_interna.whatsapp_editor_rascunhos from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_modelos_meta_estados (
id bigint GENERATED ALWAYS AS IDENTITY NOT NULL, submissao_id uuid NOT NULL, estado text NOT NULL, observado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_modelos_meta_estados enable row level security;
revoke all on table mensageria_interna.whatsapp_modelos_meta_estados from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_modelos_meta_submissoes (
id uuid DEFAULT gen_random_uuid() NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, rascunho_id uuid NOT NULL, waba text NOT NULL, nome text NOT NULL, meta_id text, criado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes enable row level security;
revoke all on table mensageria_interna.whatsapp_modelos_meta_submissoes from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_outbox_config (
empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, modo text DEFAULT 'desativado'::text NOT NULL, cliente_teste text, inicio_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL, expira_em timestamp with time zone
);
alter table mensageria_interna.whatsapp_outbox_config enable row level security;
revoke all on table mensageria_interna.whatsapp_outbox_config from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_outbox_eventos (
id uuid DEFAULT gen_random_uuid() NOT NULL, empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, evento_codigo text NOT NULL, ocorrencia text NOT NULL, ocorrido_em timestamp with time zone NOT NULL, disponivel_em timestamp with time zone NOT NULL, invalidado_em timestamp with time zone, snapshot jsonb NOT NULL, registrado_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL, estado text DEFAULT 'pendente'::text NOT NULL, tentativas integer DEFAULT 0 NOT NULL, reserva uuid, reserva_ate timestamp with time zone
);
alter table mensageria_interna.whatsapp_outbox_eventos enable row level security;
revoke all on table mensageria_interna.whatsapp_outbox_eventos from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_outbox_tentativas (
reserva uuid NOT NULL, evento_id uuid NOT NULL, numero integer NOT NULL, estado text NOT NULL, waba text NOT NULL, phone text NOT NULL, recebedor_hash bytea, wamid text, iniciada_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL, despachada_em timestamp with time zone, atualizada_em timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);
alter table mensageria_interna.whatsapp_outbox_tentativas enable row level security;
revoke all on table mensageria_interna.whatsapp_outbox_tentativas from public,anon,authenticated,service_role;
create table mensageria_interna.whatsapp_regras_evento (
empresa_id uuid NOT NULL, unidade_id uuid NOT NULL, evento_codigo text NOT NULL, lote_ativo_desde timestamp with time zone, servico_banho_id uuid, modo_confirmacao text, antecedencia_minutos integer, hora_local time without time zone, janela_inicio time without time zone, janela_fim time without time zone, modelo_rascunho_id uuid, meta_template_id text, meta_nome text, meta_idioma text, meta_corpo text, tags_parametros text[], validada_em timestamp with time zone
);
alter table mensageria_interna.whatsapp_regras_evento enable row level security;
revoke all on table mensageria_interna.whatsapp_regras_evento from public,anon,authenticated,service_role;
alter table mensageria_interna.whatsapp_auditoria_central add constraint whatsapp_auditoria_central_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_comercial_config add constraint whatsapp_comercial_config_pkey PRIMARY KEY (empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_comercial_config add constraint whatsapp_comercial_config_check CHECK (((NOT ativo) OR (inicio_operacao IS NOT NULL)));
alter table mensageria_interna.whatsapp_comercial_config add constraint whatsapp_comercial_teste_prazo_check CHECK (((cliente_teste IS NULL) = (teste_expira_em IS NULL)));
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_origem_check CHECK ((origem = ANY (ARRAY['whatsapp'::text, 'presencial'::text, 'contrato'::text, 'formulario'::text, 'declaracao_titular'::text])));
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_referencia_check CHECK (((length(btrim(referencia)) >= 5) AND (length(btrim(referencia)) <= 250)));
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_telefone_hash_check CHECK ((telefone_hash ~ '^[a-f0-9]{64}$'::text));
alter table mensageria_interna.whatsapp_declaracoes_lote add constraint whatsapp_declaracoes_lote_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_declaracoes_lote add constraint whatsapp_declaracoes_lote_check CHECK (((clientes_registrados >= 0) AND (clientes_registrados <= clientes_declarados)));
alter table mensageria_interna.whatsapp_declaracoes_lote add constraint whatsapp_declaracoes_lote_clientes_declarados_check CHECK ((clientes_declarados > 0));
alter table mensageria_interna.whatsapp_editor_publicacoes add constraint whatsapp_editor_publicacoes_pkey PRIMARY KEY (rascunho_id);
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_empresa_id_unidade_id_evento_codi_key UNIQUE (empresa_id, unidade_id, evento_codigo, versao);
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_nome_check CHECK (((length(btrim(nome)) >= 1) AND (length(btrim(nome)) <= 120)));
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_texto_check CHECK ((length(texto) <= 4096));
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_versao_check CHECK ((versao > 0));
alter table mensageria_interna.whatsapp_modelos_meta_estados add constraint whatsapp_modelos_meta_estados_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_modelos_meta_estados add constraint whatsapp_modelos_meta_estados_estado_check CHECK ((estado = ANY (ARRAY['RESERVADO'::text, 'INCERTO'::text, 'RECUSADO'::text, 'APPROVED'::text, 'IN_APPEAL'::text, 'PENDING'::text, 'REJECTED'::text, 'PENDING_DELETION'::text, 'DELETED'::text, 'DISABLED'::text, 'PAUSED'::text, 'LIMIT_EXCEEDED'::text, 'ARCHIVED'::text, 'UNKNOWN'::text])));
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submiss_empresa_id_unidade_id_rascunh_key UNIQUE (empresa_id, unidade_id, rascunho_id);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_waba_nome_key UNIQUE (waba, nome);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_meta_id_check CHECK ((meta_id ~ '^[0-9]{5,32}$'::text));
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_nome_check CHECK ((nome ~ '^kaza_editor_[a-f0-9]{32}$'::text));
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_waba_check CHECK ((waba ~ '^[0-9]{5,32}$'::text));
alter table mensageria_interna.whatsapp_outbox_config add constraint whatsapp_outbox_config_pkey PRIMARY KEY (empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_outbox_config add constraint whatsapp_outbox_config_check CHECK (((modo <> 'piloto'::text) OR ((cliente_teste IS NOT NULL) AND (expira_em IS NOT NULL))));
alter table mensageria_interna.whatsapp_outbox_config add constraint whatsapp_outbox_config_check1 CHECK (((modo <> 'comercial'::text) OR (cliente_teste IS NULL)));
alter table mensageria_interna.whatsapp_outbox_config add constraint whatsapp_outbox_config_modo_check CHECK ((modo = ANY (ARRAY['desativado'::text, 'piloto'::text, 'comercial'::text])));
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_pkey PRIMARY KEY (id);
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_empresa_id_unidade_id_evento_codigo_key UNIQUE (empresa_id, unidade_id, evento_codigo, ocorrencia);
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_reserva_key UNIQUE (reserva);
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_estado_check CHECK ((estado = ANY (ARRAY['pendente'::text, 'reservada'::text, 'despachando'::text, 'aceita'::text, 'incerta'::text, 'bloqueada'::text, 'falhou'::text, 'entregue'::text, 'lida'::text])));
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_ocorrencia_check CHECK (((length(ocorrencia) >= 1) AND (length(ocorrencia) <= 250)));
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_snapshot_check CHECK (((jsonb_typeof(snapshot) = 'object'::text) AND (pg_column_size(snapshot) <= 24000)));
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_tentativas_check CHECK (((tentativas >= 0) AND (tentativas <= 3)));
alter table mensageria_interna.whatsapp_outbox_tentativas add constraint whatsapp_outbox_tentativas_pkey PRIMARY KEY (reserva);
alter table mensageria_interna.whatsapp_outbox_tentativas add constraint whatsapp_outbox_tentativas_evento_id_numero_key UNIQUE (evento_id, numero);
alter table mensageria_interna.whatsapp_outbox_tentativas add constraint whatsapp_outbox_tentativas_waba_phone_wamid_key UNIQUE (waba, phone, wamid);
alter table mensageria_interna.whatsapp_outbox_tentativas add constraint whatsapp_outbox_tentativas_estado_check CHECK ((estado = ANY (ARRAY['reservada'::text, 'despachando'::text, 'aceita'::text, 'incerta'::text, 'bloqueada'::text, 'falhou'::text, 'entregue'::text, 'lida'::text, 'limitada'::text, 'interrompida'::text, 'liberada'::text])));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_pkey PRIMARY KEY (empresa_id, unidade_id, evento_codigo);
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_antecedencia_minutos_check CHECK (((antecedencia_minutos >= 1) AND (antecedencia_minutos <= 10080)));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_check CHECK (((evento_codigo <> 'RESUMO_USO_PACOTE'::text) OR (lote_ativo_desde IS NULL) OR (servico_banho_id IS NOT NULL)));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_check1 CHECK (((evento_codigo <> 'CONFIRMACAO_AGENDAMENTO'::text) OR (lote_ativo_desde IS NULL) OR ((modo_confirmacao IS NOT NULL) AND (janela_inicio IS NOT NULL) AND (janela_fim IS NOT NULL) AND (janela_inicio < janela_fim) AND ((modo_confirmacao <> ALL (ARRAY['vespera'::text, 'mesmo_dia'::text])) OR (hora_local IS NOT NULL)) AND ((modo_confirmacao <> 'antecedencia'::text) OR (antecedencia_minutos IS NOT NULL)))));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_evento_codigo_check CHECK ((evento_codigo <> 'NOVO_AGENDAMENTO'::text));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_meta_corpo_check CHECK (((char_length(meta_corpo) >= 1) AND (char_length(meta_corpo) <= 1024)));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_meta_idioma_check CHECK ((meta_idioma ~ '^[a-z]{2}(_[A-Z]{2})?$'::text));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_meta_nome_check CHECK ((meta_nome ~ '^[a-z0-9_]{1,128}$'::text));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_meta_template_id_check CHECK ((meta_template_id ~ '^[0-9]{5,32}$'::text));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_modo_confirmacao_check CHECK ((modo_confirmacao = ANY (ARRAY['imediata'::text, 'vespera'::text, 'mesmo_dia'::text, 'antecedencia'::text])));
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_tags_parametros_check CHECK ((cardinality(tags_parametros) <= 20));
alter table mensageria_interna.whatsapp_comercial_config add constraint whatsapp_comercial_config_cliente_teste_fkey FOREIGN KEY (cliente_teste) REFERENCES clientes(id) ON UPDATE CASCADE ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_comercial_config add constraint whatsapp_comercial_config_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_cliente_id_fkey FOREIGN KEY (cliente_id) REFERENCES clientes(id) ON UPDATE CASCADE ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_destinatario_id_fkey FOREIGN KEY (destinatario_id) REFERENCES mensageria_destinatarios(id) ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_consentimentos add constraint whatsapp_consentimentos_operador_id_fkey FOREIGN KEY (operador_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_declaracoes_lote add constraint whatsapp_declaracoes_lote_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_editor_publicacoes add constraint whatsapp_editor_publicacoes_operador_id_fkey FOREIGN KEY (operador_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_editor_publicacoes add constraint whatsapp_editor_publicacoes_rascunho_id_fkey FOREIGN KEY (rascunho_id) REFERENCES mensageria_interna.whatsapp_editor_rascunhos(id) ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_evento_codigo_fkey FOREIGN KEY (evento_codigo) REFERENCES mensageria_eventos_catalogo(codigo);
alter table mensageria_interna.whatsapp_editor_rascunhos add constraint whatsapp_editor_rascunhos_operador_id_fkey FOREIGN KEY (operador_id) REFERENCES auth.users(id) ON DELETE RESTRICT;
alter table mensageria_interna.whatsapp_modelos_meta_estados add constraint whatsapp_modelos_meta_estados_submissao_id_fkey FOREIGN KEY (submissao_id) REFERENCES mensageria_interna.whatsapp_modelos_meta_submissoes(id);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_modelos_meta_submissoes add constraint whatsapp_modelos_meta_submissoes_rascunho_id_fkey FOREIGN KEY (rascunho_id) REFERENCES mensageria_interna.whatsapp_editor_publicacoes(rascunho_id);
alter table mensageria_interna.whatsapp_outbox_config add constraint whatsapp_outbox_config_cliente_teste_fkey FOREIGN KEY (cliente_teste) REFERENCES clientes(id);
alter table mensageria_interna.whatsapp_outbox_eventos add constraint whatsapp_outbox_eventos_empresa_id_unidade_id_evento_codig_fkey FOREIGN KEY (empresa_id, unidade_id, evento_codigo) REFERENCES mensageria_interna.whatsapp_regras_evento(empresa_id, unidade_id, evento_codigo);
alter table mensageria_interna.whatsapp_outbox_tentativas add constraint whatsapp_outbox_tentativas_evento_id_fkey FOREIGN KEY (evento_id) REFERENCES mensageria_interna.whatsapp_outbox_eventos(id);
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_empresa_id_unidade_id_fkey FOREIGN KEY (empresa_id, unidade_id) REFERENCES mensageria_interna.unidades(empresa_id, unidade_id);
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_evento_codigo_fkey FOREIGN KEY (evento_codigo) REFERENCES mensageria_eventos_catalogo(codigo);
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_modelo_rascunho_id_fkey FOREIGN KEY (modelo_rascunho_id) REFERENCES mensageria_interna.whatsapp_editor_publicacoes(rascunho_id);
alter table mensageria_interna.whatsapp_regras_evento add constraint whatsapp_regras_evento_servico_banho_id_fkey FOREIGN KEY (servico_banho_id) REFERENCES servicos(id);
CREATE INDEX whatsapp_auditoria_central_escopo_idx ON mensageria_interna.whatsapp_auditoria_central USING btree (empresa_id, unidade_id, ocorrido_em DESC, id DESC);
CREATE INDEX whatsapp_consentimentos_cliente_recente_idx ON mensageria_interna.whatsapp_consentimentos USING btree (cliente_id, registrado_em DESC, id DESC);
CREATE INDEX whatsapp_modelos_meta_estados_ultima ON mensageria_interna.whatsapp_modelos_meta_estados USING btree (submissao_id, id DESC);
CREATE INDEX whatsapp_confirmacoes_ativas_por_ocorrencia ON mensageria_interna.whatsapp_outbox_eventos USING btree (ocorrencia) WHERE ((evento_codigo = 'CONFIRMACAO_AGENDAMENTO'::text) AND (invalidado_em IS NULL));
CREATE INDEX whatsapp_outbox_eventos_recuperar ON mensageria_interna.whatsapp_outbox_eventos USING btree (empresa_id, unidade_id, reserva_ate, id) WHERE (estado = ANY (ARRAY['reservada'::text, 'despachando'::text]));
CREATE INDEX whatsapp_outbox_eventos_prontas ON mensageria_interna.whatsapp_outbox_eventos USING btree (empresa_id, unidade_id, disponivel_em, id) WHERE ((estado = 'pendente'::text) AND (invalidado_em IS NULL));