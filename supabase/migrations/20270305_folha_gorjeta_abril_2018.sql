-- Folha de Pagamento, Gorjeta: duas linhas de abril/2018 com gorjeta zero recebem o valor dos holerites da época, uma vez, e travam de novo. Pedido do usuário (02/01/2027).
-- Só muda a lista de linhas abertas na trava: as três de antes já entraram e fecham. Nenhuma tela e nenhum outro valor mudam. Os valores entram direto no banco, nunca em arquivo.

do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.travar_mes_fechado()')) is distinct from '33e263952770b192eabb7600b1ffe0a6' then raise exception 'travar_mes_fechado mudou no banco. Rever este arquivo antes de aplicar.'; end if;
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
  -- A gorjeta zerada só se completa, com o ponto se houver, nas duas linhas autorizadas em 02/01/2027: são as únicas zeradas do mês e do departamento abaixo
  if tg_op = 'UPDATE' and tg_table_name = 'resultado_mes' and old.competencia < '2024-01' then
    if (select bool_and(((n.key in ('ponto_premio', 'premio', 'banco_horas', 'feriado', 'mes_pct') and o.valor = 'null')
                         or (n.key in ('ponto_gorjeta', 'gorjeta') and new.gorjeta > 0 and old.gorjeta = 0 and old.ponto_gorjeta = 0 and old.unidade = 'Itaim'
                             and (old.competencia, old.departamento) in (('2018-04', 'Limpeza'), ('2018-04', 'Cozinha')))) is true)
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

-- As duas linhas são só duas, e nenhuma mudou.
do $depois$
declare v_n integer;
begin
  select count(*) into v_n from fechamento_folha.resultado_mes x where x.gorjeta = 0 and x.ponto_gorjeta = 0 and x.unidade = 'Itaim' and (x.competencia, x.departamento) in (('2018-04', 'Limpeza'), ('2018-04', 'Cozinha'));
  if v_n > 2 then raise exception 'A regra abriu % linhas, e não duas. Nada foi aplicado.', v_n; end if;
  if (select count(*) || md5(coalesce(sum(hashtext(x::text)::bigint), 0)::text) from fechamento_folha.resultado_mes x) <> current_setting('folha.linhas_antes') then raise exception 'Alguma linha mudou. Nada foi aplicado.'; end if;
end $depois$;
