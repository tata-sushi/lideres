-- Folha de Pagamento: resultado_mes passa a aceitar o prêmio de antes de janeiro/2024, tirado da folha paga.
-- Pedido do usuário (01/01/2027). Desses meses só existem o ponto e o valor do prêmio: sem dias, banco de horas, bonificação nem feriado.
-- A linha que já tem a gorjeta recebe o prêmio uma vez só, sem mudar mais nada, e trava de novo. De janeiro/2024 em diante, nada muda.
-- Este arquivo só abre o lugar: os valores entram direto no banco, nunca em arquivo.

-- Para se alguém mudou no banco o que este arquivo troca. Depois, guarda o que as abas recebem hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.travar_mes_fechado()')) is distinct from '6cfb8ae30dbe2effc2cc3882915ad984' then raise exception 'travar_mes_fechado mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  if (select count(*) from pg_constraint c where c.conrelid = 'fechamento_folha.resultado_mes'::regclass and md5(pg_get_constraintdef(c.oid)) in ('ec770ddf1be55ca6dc5394089736033c', '4e9054899ecaa951f9131a82aeabd8ac')) <> 2 then raise exception 'As regras de resultado_mes mudaram no banco. Rever este arquivo antes de aplicar.'; end if;
  if exists (select 1 from fechamento_folha.resultado_mes r where r.competencia < '2024-01' and r.premio is not null) then raise exception 'Já há prêmio antes de janeiro/2024. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), ''), true);
  perform set_config('folha.telas_antes', case when nullif(current_setting('request.jwt.claims', true), '') is null then '' else (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct r.competencia from fechamento_folha.resultado_mes r where r.competencia < '2024-01' or r.competencia in ('2024-01', '2026-12')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct r.competencia from fechamento_folha.resultado_mes r where r.competencia in ('2024-01', '2025-06', '2026-12') and r.premio > 0) k))) ) end, true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('folha.linhas_antes', (select count(*) || md5(coalesce(sum(hashtext(r::text)::bigint), 0)::text) from fechamento_folha.resultado_mes r), true);
end $antes$;

alter table fechamento_folha.resultado_mes
  drop constraint resultado_mes_antes_da_folha,
  drop constraint resultado_mes_completo,
  -- antes de janeiro/2024: a gorjeta e, se houver, o ponto e o valor do prêmio, sempre os dois juntos. O resto não existe
  add constraint resultado_mes_antes_da_folha check (competencia >= '2024-01' or (origem = 'importado' and num_nonnulls(ponto_premio, premio) in (0, 2) and num_nonnulls(dias, dias_periodo, banco_horas, bonificacao, feriado, feriado_minutos) = 0)),
  add constraint resultado_mes_completo check (competencia < '2024-01' or num_nonnulls(ponto_premio, dias, dias_periodo, premio, banco_horas, bonificacao) = case when origem = 'importado' and premio is null then 0 else 6 end);

-- A de antes, com mais uma exceção: antes de janeiro/2024, a linha de resultado_mes sem prêmio recebe o prêmio uma vez. Mudar qualquer outra coisa, mudar de novo e apagar continuam recusados.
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
  -- antes de janeiro/2024, a linha de resultado_mes sem prêmio recebe o prêmio uma vez, sem mudar mais nada. Depois trava de novo
  if tg_op = 'UPDATE' and tg_table_name = 'resultado_mes' and old.competencia < '2024-01' then
    if old.premio is null and new.premio is not null
       and to_jsonb(new) - array['ponto_premio', 'premio', 'atualizado_em', 'atualizado_por'] = to_jsonb(old) - array['ponto_premio', 'premio', 'atualizado_em', 'atualizado_por'] then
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
declare v_erro text := ''; v_mes text; r record; v_n integer;
begin
  select x.competencia, x.matricula, x.unidade into r from fechamento_folha.resultado_mes x where x.competencia < '2024-01' order by x.competencia desc, x.matricula limit 1;
  if found then
    begin
      update fechamento_folha.resultado_mes x set ponto_premio = 1, premio = 10 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; get diagnostics v_n = row_count;
      if v_n <> 1 then v_erro := v_erro || ' não recebeu o prêmio;'; end if;
      begin update fechamento_folha.resultado_mes x set premio = 20 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou mudar de novo;'; exception when raise_exception then null; end;
      begin update fechamento_folha.resultado_mes x set ponto_premio = null, premio = null where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou tirar;'; exception when raise_exception then null; end;
      raise exception using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    begin update fechamento_folha.resultado_mes x set ponto_premio = 1, premio = 10, gorjeta = x.gorjeta + 1 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou mudar a gorjeta;'; exception when raise_exception then null; end;
    begin update fechamento_folha.resultado_mes x set premio = 10 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou prêmio sem ponto;'; exception when check_violation then null; end;
    begin delete from fechamento_folha.resultado_mes x where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade; v_erro := v_erro || ' aceitou apagar;'; exception when raise_exception then null; end;
  end if;
  if v_erro <> '' then raise exception 'A trava não ficou como devia:% nada foi aplicado.', v_erro; end if;
  if (select count(*) || md5(coalesce(sum(hashtext(x::text)::bigint), 0)::text) from fechamento_folha.resultado_mes x) <> current_setting('folha.linhas_antes') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
  if current_setting('folha.telas_antes') <> '' then
    perform set_config('request.jwt.claims', (select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), true);
    if (select md5(concat_ws('#',
      (select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia < '2024-01' or x.competencia in ('2024-01', '2026-12')) k),
      (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia in ('2024-01', '2025-06', '2026-12') and x.premio > 0) k)))) <> current_setting('folha.telas_antes') then raise exception 'Alguma tela mudou sem prêmio novo. Nada foi aplicado.'; end if;
    perform set_config('request.jwt.claims', '', true);
  end if;
end $depois$;
