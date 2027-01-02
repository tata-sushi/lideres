-- Folha de Pagamento: antes de janeiro/2024, resultado_mes passa a aceitar o banco de horas, o feriado e o % do mês de cada pessoa. Pedido do usuário (02/01/2027).
-- Só completa o que está vazio, cada campo uma vez. O que já está gravado não muda, e depois trava de novo. De janeiro/2024 em diante, nada muda.
-- O % do mês, de junho/2020 a dezembro/2023, é o da planilha e fica em campo próprio (mes_pct): dias é inteiro e não passa do período.
-- Seis linhas com prêmio e gorjeta zero recebem a gorjeta que faltou. E quem só tem banco de horas ou feriado no mês entra em linha nova.
-- Este arquivo só abre o lugar: os valores entram direto no banco, nunca em arquivo.

-- Para se alguém mudou no banco o que este arquivo troca. Depois, guarda as linhas e o que as abas recebem hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.travar_mes_fechado()')) is distinct from '9bb138d9c0c1e44ec077bf0ea10abc97' then raise exception 'travar_mes_fechado mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  if (select md5(pg_get_constraintdef(c.oid)) from pg_constraint c where c.conrelid = 'fechamento_folha.resultado_mes'::regclass and c.conname = 'resultado_mes_antes_da_folha') is distinct from '68b3c0fcb9df770e27b10c311df0dc75' then raise exception 'A regra de resultado_mes mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), ''), true);
  perform set_config('folha.telas_antes', case when nullif(current_setting('request.jwt.claims', true), '') is null then '' else (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia < '2024-01' or x.competencia in ('2024-01', '2026-12')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia in ('2021-06', '2023-12', '2024-01', '2026-12') and x.premio > 0) k)))) end, true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('folha.linhas_antes', (select count(*) || md5(coalesce(sum(hashtext(to_jsonb(r)::text)::bigint), 0)::text) from fechamento_folha.resultado_mes r), true);
end $antes$;

alter table fechamento_folha.resultado_mes
  add column mes_pct numeric,
  drop constraint resultado_mes_antes_da_folha,
  -- antes de janeiro/2024: a gorjeta e, se houver, o prêmio (ponto e valor juntos), o banco de horas e o feriado. O resto não existe. Quem só tem banco de horas ou feriado entra com ponto e valor do prêmio zero: assim não aparece nas abas Gorjeta e Premiação
  add constraint resultado_mes_antes_da_folha check (competencia >= '2024-01' or (origem = 'importado' and num_nonnulls(ponto_premio, premio) in (0, 2) and num_nonnulls(dias, dias_periodo, bonificacao, feriado_minutos) = 0 and (ponto_gorjeta > 0 or premio is not null))),
  -- em %, como 96.77; pode passar de 100, como na planilha. Até 1 seria a fração, e não o %
  add constraint resultado_mes_pct check (mes_pct is null or (competencia between '2020-06' and '2023-12' and (mes_pct = 0 or mes_pct > 1) and mes_pct < 1000));

-- A de antes, com a exceção do prêmio aberta também para o banco de horas, o feriado, o % do mês e as seis gorjetas. Mudar o que já tem valor, mudar de novo, tirar e apagar continuam recusados.
create or replace function fechamento_folha.travar_mes_fechado()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if tg_op = 'TRUNCATE' then
    perform 1 from fechamento_folha.competencias for share;   -- espera quem estiver fechando um mês
    if exists (select 1 from fechamento_folha.competencias where fechada) then
      raise exception 'Há mês fechado: % não pode ser esvaziada.', tg_table_name;
    end if;
    return null;
  end if;
  -- antes de janeiro/2024, a linha de resultado_mes recebe o que ainda está vazio (o prêmio com o ponto, o banco de horas, o feriado e o % do mês), cada campo uma vez, sem mudar mais nada. Depois trava de novo.
  -- A gorjeta zerada só se completa, com o ponto junto, nas seis linhas autorizadas em 02/01/2027: são as únicas zeradas do mês e do departamento abaixo
  if tg_op = 'UPDATE' and tg_table_name = 'resultado_mes' and old.competencia < '2024-01' then
    if (select bool_and(((n.key in ('ponto_premio', 'premio', 'banco_horas', 'feriado', 'mes_pct') and o.valor = 'null')
                         or (n.key in ('ponto_gorjeta', 'gorjeta') and new.gorjeta > 0 and old.ponto_gorjeta = 0 and old.premio > 0 and old.unidade = 'Itaim'
                             and (old.competencia, old.departamento) in (('2020-05', 'Salão'), ('2020-06', 'Salão'), ('2020-06', 'Delivery'), ('2020-07', 'Salão'), ('2020-07', 'Delivery'), ('2021-02', 'Delivery')))) is true)
          from jsonb_each(to_jsonb(new) - array['atualizado_em', 'atualizado_por']) n cross join lateral (select to_jsonb(old) -> n.key as valor) o where n.value <> o.valor) then
      return new;
    end if;
  end if;
  if tg_op <> 'INSERT' and not (fechamento_folha.competencia_aberta(old.competencia) or (tg_table_name = 'faturamento_mes' and old.competencia < '2024-01')) then
    raise exception 'O mês % está fechado e não pode ser alterado.', old.competencia;
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  if not (fechamento_folha.competencia_aberta(new.competencia)
          or (new.competencia < '2024-01' and (tg_table_name = 'faturamento_mes' or (tg_table_name = 'resultado_mes' and tg_op = 'INSERT')))) then
    raise exception 'O mês % está fechado ou não existe.', new.competencia;
  end if;
  return new;
end $$;

-- As regras, na prática: cada tentativa é desfeita aqui mesmo. Depois, as telas e as linhas têm de estar como antes.
do $depois$
declare v_erro text := ''; r record; v_n integer;
begin
  select x.competencia, x.matricula, x.unidade into r from fechamento_folha.resultado_mes x where x.competencia between '2020-06' and '2023-12' and x.banco_horas is null and x.feriado is null order by x.competencia desc, x.matricula limit 1;
  if found then
    begin
      update fechamento_folha.resultado_mes x set banco_horas = 10, feriado = 20, mes_pct = 103.3 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; get diagnostics v_n = row_count;
      if v_n <> 1 then v_erro := v_erro || ' não recebeu;'; end if;
      begin update fechamento_folha.resultado_mes x set mes_pct = 100 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou mudar de novo;'; exception when raise_exception then null; end;
      begin update fechamento_folha.resultado_mes x set feriado = null where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou tirar;'; exception when raise_exception then null; end;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    begin update fechamento_folha.resultado_mes x set banco_horas = 10, gorjeta = x.gorjeta + 1 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou mudar a gorjeta;'; exception when raise_exception then null; end;
    begin update fechamento_folha.resultado_mes x set mes_pct = 0.97 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou a fração no lugar do %;'; exception when check_violation then null; end;
    begin update fechamento_folha.resultado_mes x set dias = 20, dias_periodo = 30 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou dias;'; exception when raise_exception then null; end;
    begin delete from fechamento_folha.resultado_mes x where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou apagar;'; exception when raise_exception then null; end;
  end if;
  if (select count(*) from fechamento_folha.resultado_mes x where x.competencia < '2024-01' and x.ponto_gorjeta = 0 and x.premio > 0 and x.unidade = 'Itaim' and (x.competencia, x.departamento) in (('2020-05', 'Salão'), ('2020-06', 'Salão'), ('2020-06', 'Delivery'), ('2020-07', 'Salão'), ('2020-07', 'Delivery'), ('2021-02', 'Delivery'))) > 6 then v_erro := v_erro || ' abriu mais de seis gorjetas;'; end if;
  if v_erro <> '' then raise exception 'A trava não ficou como devia:% nada foi aplicado.', v_erro; end if;
  if (select count(*) || md5(coalesce(sum(hashtext((to_jsonb(x) - 'mes_pct')::text)::bigint), 0)::text) from fechamento_folha.resultado_mes x) <> current_setting('folha.linhas_antes') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
  if current_setting('folha.telas_antes') <> '' then
    perform set_config('request.jwt.claims', (select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), true);
    if (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia < '2024-01' or x.competencia in ('2024-01', '2026-12')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia in ('2021-06', '2023-12', '2024-01', '2026-12') and x.premio > 0) k)))) <> current_setting('folha.telas_antes') then raise exception 'Alguma tela mudou sem valor novo. Nada foi aplicado.'; end if;
    perform set_config('request.jwt.claims', '', true);
  end if;
end $depois$;
