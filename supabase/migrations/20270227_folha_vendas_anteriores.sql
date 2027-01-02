-- Folha de Pagamento, Premiação: o Controle de vendas com todos os meses que têm pedidos, até o fim do ano escolhido, e não só o ano e o anterior.
-- Antes de 2024 não há planilha do prêmio: os pedidos vêm do Faturamento, sem orçamento nem metas. De janeiro/2024 em diante nenhum número muda.
-- Os meses do filtro da Premiação saem de outra leitura e continuam os mesmos.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda uma marca do que ela devolve hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.controle_vendas(integer)')) is distinct from '476d1595925e78132c2ee1858cb131a2' then raise exception 'controle_vendas mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('folha.vendas_antes', (select coalesce(md5(string_agg(to_jsonb(v)::text, '|' order by a, v.competencia, v.unidade)), 'nada') from generate_series(2024, 2030) a cross join lateral fechamento_folha.controle_vendas(a) v), true);
end $antes$;

create or replace function fechamento_folha.controle_vendas(p_ano integer)
returns table(competencia text, unidade text, budget integer, minimo text, meta text, supermeta integer, pedidos integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with foto as (                                      -- numero: nulo quando o texto da planilha não é um número inteiro
    select h.competencia, h.unidade, h.chave, h.condicao, case when h.condicao ~ '^[0-9]{1,9}$' then h.condicao::integer end as numero
      from fechamento_folha.premio_regra_historico h
     where h.tipo = 'limite' and h.departamento is null and h.quadro = 1 and starts_with(h.chave, 'pedidos_') and left(h.competencia, 4)::integer <= p_ano
  )
  select t.competencia, t.unidade,
         max(t.numero)   filter (where t.chave = 'pedidos_budget'),
         max(t.condicao) filter (where t.chave = 'pedidos_faixa_1'),
         max(t.condicao) filter (where t.chave = 'pedidos_faixa_meio'),
         max(t.numero)   filter (where t.chave = 'pedidos_super_meta'),
         max(t.numero)   filter (where t.chave = 'pedidos_realizados')
    from foto t group by t.competencia, t.unidade
  union all                                           -- antes da planilha: só os pedidos, os do Faturamento
  select f.competencia, f.unidade, null, null, null, null, f.pedidos
    from fechamento_folha.faturamento_mes f where f.competencia < '2024-01' and left(f.competencia, 4)::integer <= p_ano and f.pedidos is not null
  union all
  select competencia, unidade, q.orcado, 'Até ' || x.minimo, case when x.maximo > x.minimo + 1 then (x.minimo + 1) || ' a ' || (x.maximo - 1) end, x.maximo, f.pedidos
    from fechamento_folha.competencias c
    join (fechamento_folha.meta_pedidos q full join fechamento_folha.faturamento_mes f using (competencia, unidade)) using (competencia)
    left join fechamento_folha.faixa_pedidos() x using (competencia, unidade)
   where competencia >= '2027-01' and left(competencia, 4)::integer <= p_ano and num_nonnulls(q.orcado, f.pedidos) > 0;
$$;

-- De 2024 em diante, o ano e o anterior têm de sair iguais aos de antes. Antes de 2024, um mês por unidade com pedidos no Faturamento, sem nada além deles.
do $depois$
begin
  if (select coalesce(md5(string_agg(to_jsonb(v)::text, '|' order by a, v.competencia, v.unidade)), 'nada') from generate_series(2024, 2030) a cross join lateral fechamento_folha.controle_vendas(a) v where v.competencia >= '2024-01' and left(v.competencia, 4)::integer >= a - 1) <> current_setting('folha.vendas_antes') then raise exception 'Mudou mês de 2024 em diante. Nada foi aplicado.'; end if;
  if exists (select 1 from fechamento_folha.controle_vendas(2023) v full join (select * from fechamento_folha.faturamento_mes where competencia < '2024-01' and pedidos is not null) f using (competencia, unidade) where v.pedidos is distinct from f.pedidos or num_nonnulls(v.budget, v.minimo, v.meta, v.supermeta) > 0) then raise exception 'Os meses antes de 2024 não são os do Faturamento. Nada foi aplicado.'; end if;
  if exists (select 1 from fechamento_folha.controle_vendas(2030) v group by v.competencia, v.unidade having count(*) > 1) then raise exception 'Mês repetido. Nada foi aplicado.'; end if;
  if has_function_privilege('anon', 'fechamento_folha.controle_vendas(integer)', 'execute') or has_function_privilege('authenticated', 'fechamento_folha.controle_vendas(integer)', 'execute') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
