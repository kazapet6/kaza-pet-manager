DO $patch$
DECLARE src text; novo text;
BEGIN
 SELECT pg_get_functiondef('public.natal_2026_receber(uuid,text,text,text,date,time,text,text,boolean)'::regprocedure) INTO src;
 IF strpos(src, 'p_data not between ''2026-12-01'' and ''2026-12-31''')=0 OR strpos(src, 'extract(dow from p_data) not between 2 and 6')=0 THEN RAISE EXCEPTION 'Versao inesperada da funcao natal'; END IF;
 novo := replace(src, 'p_data not between ''2026-12-01'' and ''2026-12-31''', 'p_data not between ''2026-12-01'' and ''2026-12-30'' or p_data = date ''2026-12-25''');
 novo := replace(novo, 'extract(dow from p_data) not between 2 and 6', '(extract(dow from p_data) not between 2 and 6 and p_data <> date ''2026-12-21'')');
 EXECUTE novo;
END $patch$;
