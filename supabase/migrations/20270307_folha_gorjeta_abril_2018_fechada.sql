-- Folha de Pagamento, Gorjeta: fecha as duas linhas de abril/2018 que a 20270305 abriu e que ficaram sem uso. Pedido do usuário (02/01/2027).
-- As duas gorjetas já estão somadas na linha Extras daquele mês: gravar de novo contaria duas vezes. A trava volta a ser exatamente a da 20270304, e nenhum valor muda.

do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.travar_mes_fechado()')) is distinct from 'b7dfadffb0badd1cdf3cc9f17fa44690' then raise exception 'travar_mes_fechado mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('folha.linhas_antes', (select count(*) || md5(coalesce(sum(hashtext(r::text)::bigint), 0)::text) from fechamento_folha.resultado_mes r), true);
end $antes$;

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
  -- A gorjeta zerada só se completa, com o ponto se houver, nas três linhas autorizadas em 02/01/2027: são as únicas zeradas do mês e do departamento abaixo
  if tg_op = 'UPDATE' and tg_table_name = 'resultado_mes' and old.competencia < '2024-01' then
    if (select bool_and(((n.key in ('ponto_premio', 'premio', 'banco_horas', 'feriado', 'mes_pct') and o.valor = 'null')
                         or (n.key in ('ponto_gorjeta', 'gorjeta') and new.gorjeta > 0 and old.gorjeta = 0 and old.ponto_gorjeta = 0 and old.premio > 0 and old.unidade = 'Itaim'
                             and (old.competencia, old.departamento) in (('2020-05', 'Delivery'), ('2022-03', 'Limpeza'), ('2022-07', 'Delivery')))) is true)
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

-- A trava é a de antes, letra por letra, e nenhuma linha antiga zerada aceita gorjeta: cada tentativa é desfeita aqui mesmo.
do $depois$
declare r record;
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'fechamento_folha.travar_mes_fechado()'::regprocedure) <> '33e263952770b192eabb7600b1ffe0a6' then raise exception 'A trava não voltou a ser a de antes. Nada foi aplicado.'; end if;
  for r in select x.competencia, x.matricula, x.unidade from fechamento_folha.resultado_mes x where x.competencia < '2024-01' and x.gorjeta = 0 and x.unidade in ('Itaim', 'Pinheiros') loop
    begin
      update fechamento_folha.resultado_mes x set gorjeta = 1 where x.competencia = r.competencia and x.matricula = r.matricula and x.unidade = r.unidade;
      raise exception using errcode = 'P0099', message = 'Uma linha de ' || r.competencia || ' ainda aceita gorjeta. Nada foi aplicado.';
    exception when raise_exception then null; end;
  end loop;
  if (select count(*) || md5(coalesce(sum(hashtext(x::text)::bigint), 0)::text) from fechamento_folha.resultado_mes x) <> current_setting('folha.linhas_antes') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
end $depois$;
