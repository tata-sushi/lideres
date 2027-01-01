-- Folha de Pagamento: resultado_mes passa a aceitar a gorjeta de abril/2018 a dezembro/2023, importada da folha paga e das planilhas.
-- Só a entrada, só a gorjeta e só direto no banco. Depois de gravada, a linha não muda nem sai. Nenhuma tela mostra esses meses, e de janeiro/2024 em diante nada muda.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que as telas mostram hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.travar_mes_fechado()')) is distinct from 'c511a620861468d0cb3dddf8b0a392c6' then raise exception 'A trava de mês mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  if exists (select 1 from fechamento_folha.resultado_mes r where r.competencia < '2024-01') then raise exception 'Já há resultado antes de janeiro/2024: rever antes de aplicar.'; end if;
  perform set_config('lock_timeout', '5s', true);     -- com alguém gravando, desiste em vez de segurar a página
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.telas', (select md5(concat((select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from fechamento_folha.competencias k where k.competencia >= '2024-01'),
            (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct r.competencia from fechamento_folha.resultado_mes r where r.premio > 0) k),
            tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_fechamento(), tata_plus.folha_faturamento()))), true);
  perform set_config('folha.linhas', (select coalesce(md5(string_agg(to_jsonb(r)::text, '|' order by r.competencia, r.matricula, r.unidade)), 'nada') from fechamento_folha.resultado_mes r), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- A de antes, com mais uma exceção: nos meses antes de janeiro/2024, resultado_mes aceita linha nova. Mudar e apagar continuam recusados.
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

-- Um ensaio com linhas inventadas em todos os meses antigos, desfeito no fim: entram, não mudam nem saem, e nenhuma tela percebe.
do $ensaio$
declare v_erro text; v_n integer; v_meses integer;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  begin
    select count(*) into v_meses from fechamento_folha.competencias c where c.competencia < '2024-01';
    insert into fechamento_folha.resultado_mes (competencia, matricula, unidade, nome, departamento, cargo, ponto_gorjeta, gorjeta, admissao, origem)
    select c.competencia, m.matricula, 'Itaim', 'ENSAIO', 'ENSAIO', 'ENSAIO', 7, 777.77, '2015-01-01', 'importado'
      from fechamento_folha.competencias c cross join (select 'ENSAIO' as matricula union all (select r.matricula from fechamento_folha.resultado_mes r where r.ponto_gorjeta > 0 order by r.competencia desc, r.matricula limit 1)) m where c.competencia < '2024-01';
    get diagnostics v_n = row_count;
    if v_n < v_meses or v_meses = 0 and v_n > 0 then v_erro := 'a entrada das linhas'; end if;
    if v_erro is null and v_n > 0 then
      begin update fechamento_folha.resultado_mes set gorjeta = 1 where matricula = 'ENSAIO'; v_erro := 'aceitou alterar'; exception when raise_exception then null; end;
      begin delete from fechamento_folha.resultado_mes where matricula = 'ENSAIO'; v_erro := 'aceitou apagar'; exception when raise_exception then null; end;
    end if;
    if v_erro is null and (select md5(concat((select string_agg(tata_plus.folha_gorjeta(k.competencia)::text, '|' order by k.competencia) from fechamento_folha.competencias k where k.competencia >= '2024-01'),
            (select string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia) from (select distinct r.competencia from fechamento_folha.resultado_mes r where r.premio > 0) k),
            tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_fechamento(), tata_plus.folha_faturamento()))) is distinct from current_setting('folha.telas') then v_erro := 'alguma tela mudou'; end if;
    raise exception using errcode = 'ENSA1', message = 'desfaz';
  exception when sqlstate 'ENSA1' then null;
  end;
  if v_erro is not null then raise exception 'O ensaio não saiu como devia: %. Nada foi aplicado.', v_erro; end if;
  perform set_config('request.jwt.claims', '', true);
  if (select coalesce(md5(string_agg(to_jsonb(r)::text, '|' order by r.competencia, r.matricula, r.unidade)), 'nada') from fechamento_folha.resultado_mes r) is distinct from current_setting('folha.linhas') then raise exception 'Alguma linha mudou ou o ensaio não foi desfeito. Nada foi aplicado.'; end if;
end $ensaio$;

-- Por último, para prender a tabela só no fim. Antes de janeiro/2024, só a gorjeta importada: sem prêmio, banco de horas, bonificação nem feriado (resultado_mes_completo já exige que os outros campos do prêmio venham vazios junto com ele).
alter table fechamento_folha.resultado_mes
  add constraint resultado_mes_antes_da_folha check (competencia >= '2024-01' or (origem = 'importado' and premio is null and num_nonnulls(feriado, feriado_minutos) = 0));

do $fim$
begin
  begin
    insert into fechamento_folha.resultado_mes (competencia, matricula, unidade, nome, departamento, cargo, ponto_gorjeta, gorjeta, admissao, origem, ponto_premio, dias, dias_periodo, premio, banco_horas, bonificacao)
    select min(c.competencia), 'ENSAIO', 'Itaim', 'ENSAIO', 'ENSAIO', 'ENSAIO', 7, 1, '2015-01-01', 'importado', 7, 30, 30, 1, 0, 0 from fechamento_folha.competencias c where c.competencia < '2024-01' having count(*) > 0;
    if found then raise exception 'A tabela aceitou prêmio antes de janeiro/2024. Nada foi aplicado.'; end if;
  exception when check_violation then null;
  end;
  if has_function_privilege('anon', 'fechamento_folha.travar_mes_fechado()', 'execute') or has_function_privilege('authenticated', 'fechamento_folha.travar_mes_fechado()', 'execute') then raise exception 'Acesso errado na trava. Nada foi aplicado.'; end if;
end $fim$;
