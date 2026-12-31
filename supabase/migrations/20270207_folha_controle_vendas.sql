-- Folha de Pagamento, Premiação: dados do quadro Controle de vendas (pedidos do mês contra o Mínimo, a Meta e a Supermeta).
-- Só leitura: nenhuma tabela nova. A resposta de folha_premiacao ganha a chave 'controle_vendas'; as outras não mudam.

do $antes$
begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('tata_plus.folha_premiacao(text)')) is distinct from '6cf3ba1be5a6e576afaafc4d51c6e161' then
    raise exception 'folha_premiacao não é a versão esperada: nada foi mudado.';
  end if;
end $antes$;

-- Uma linha por mês e unidade, do ano pedido e do anterior. Até dezembro/2026 é o que está na planilha do prêmio (premio_regra_historico),
-- sem recalcular. De janeiro/2027 em diante: orçamento (meta_pedidos), faixas (faixa_pedidos) e pedidos (faturamento_mes) dos meses já abertos.
create function fechamento_folha.controle_vendas(p_ano integer)
returns table (competencia text, unidade text, budget integer, minimo text, meta text, supermeta integer, pedidos integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with foto as (                                      -- numero: nulo quando o texto da planilha não é um número inteiro
    select h.competencia, h.unidade, h.chave, h.condicao, case when h.condicao ~ '^[0-9]{1,9}$' then h.condicao::integer end as numero
      from fechamento_folha.premio_regra_historico h
     where h.tipo = 'limite' and h.quadro = 1 and starts_with(h.chave, 'pedidos_') and left(h.competencia, 4)::integer between p_ano - 1 and p_ano
  )
  select t.competencia, t.unidade,
         max(t.numero)   filter (where t.chave = 'pedidos_budget'),
         max(t.condicao) filter (where t.chave = 'pedidos_faixa_1'),
         max(t.condicao) filter (where t.chave = 'pedidos_faixa_meio'),
         max(t.numero)   filter (where t.chave = 'pedidos_super_meta'),
         max(t.numero)   filter (where t.chave = 'pedidos_realizados')
    from foto t group by t.competencia, t.unidade
  union all
  select competencia, unidade, q.orcado, 'Até ' || x.minimo, case when x.maximo > x.minimo + 1 then (x.minimo + 1) || ' a ' || (x.maximo - 1) end, x.maximo, f.pedidos
    from fechamento_folha.competencias c
    join (fechamento_folha.meta_pedidos q full join fechamento_folha.faturamento_mes f using (competencia, unidade)) using (competencia)
    left join fechamento_folha.faixa_pedidos() x using (competencia, unidade)
   where competencia >= '2027-01' and left(competencia, 4)::integer between p_ano - 1 and p_ano and num_nonnulls(q.orcado, f.pedidos) > 0;
$$;
revoke all on function fechamento_folha.controle_vendas(integer) from public, anon, authenticated;

create or replace function tata_plus.folha_premiacao(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas   boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub     text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor   boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  v_calc    boolean;                                  -- falso: mês importado, com o que a planilha trouxe
  v_det     boolean;                                  -- há o detalhe de cada pessoa para mostrar
  v_aberta  boolean;
  v_ano     integer;
  v_pessoas jsonb;
  v_unid    jsonb;
  v_meses   jsonb;
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_calc   := c.competencia >= '2027-01';
  v_aberta := fechamento_folha.etapa_aberta(c.competencia, 'premiacao');
  v_ano    := left(c.competencia, 4)::integer;

  with importado as materialized (                    -- antes de 2027: quem tinha ponto de prêmio ou recebeu
    select r.* from fechamento_folha.resultado_mes r where r.competencia < '2027-01' and (r.ponto_premio > 0 or r.premio > 0)
  ),
  foto as materialized (                              -- o detalhe da planilha, quando já foi gravado
    select f.* from fechamento_folha.premio_mes f where not v_calc and f.competencia = c.competencia
  ),
  indicador as materialized (                         -- um número por indicador do departamento: é ele que liga a coluna à pessoa
    select i.matricula, i.unidade, i.departamento, x.*, dense_rank() over (order by i.unidade, i.departamento, x.nome, x.tipo) as id
      from importado i
      join foto f on f.matricula = i.matricula and f.unidade = i.unidade
      cross join lateral jsonb_to_recordset(f.metas) x(ordem integer, nome text, tipo text, resultado text, valor numeric, detalhe text)
     where i.competencia = c.competencia
  ),
  gente as materialized (
    select * from fechamento_folha.premio_pessoa(c.competencia) where v_calc
    union all
    select i.matricula, i.nome, i.unidade, i.departamento, i.cargo, i.ponto_premio, i.admissao, i.demissao, i.dias, i.dias_periodo, f.cheio, f.descontos, f.bonus, i.premio, f.zerado_por, false,
           coalesce((select jsonb_agg(jsonb_build_object('meta_id', x.id, 'resultado', x.resultado, 'manual', null, 'detalhe', x.detalhe, 'valor', x.valor) order by x.ordem, x.id)
                       from indicador x where x.matricula = i.matricula and x.unidade = i.unidade), '[]')
      from importado i left join foto f on f.matricula = i.matricula and f.unidade = i.unidade where i.competencia = c.competencia
  ),
  coluna as (                                         -- as metas da regra ou, no mês importado, os indicadores da planilha
    select x.unidade, x.departamento, x.id, x.nome, x.descricao, x.nivel, x.tipo, x.valor, x.automatica, x.ordem from fechamento_folha.premio_metas x where x.competencia = c.competencia
    union all
    select x.unidade, x.departamento, x.id, x.nome, null, null, x.tipo, null, null, min(x.ordem) from indicador x group by x.unidade, x.departamento, x.id, x.nome, x.tipo
  ),
  metas as (                                          -- todos os departamentos com alguém no prêmio, mesmo sem meta
    select d.unidade, d.departamento,
           coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nome', m.nome, 'descricao', m.descricao, 'nivel', m.nivel, 'tipo', m.tipo, 'valor', case when v_valor or m.tipo = 'desconto' then m.valor end,
                                                 'automatica', m.automatica, 'ordem', m.ordem) order by m.ordem, m.id) filter (where m.id is not null), '[]') as metas
      from (select g.unidade, g.departamento from gente g union select x.unidade, x.departamento from coluna x) d
      left join coluna m on m.unidade = d.unidade and m.departamento = d.departamento
     group by d.unidade, d.departamento
  )
  select (select coalesce(jsonb_agg(case when v_valor then to_jsonb(g) || jsonb_build_object('acrescimo', coalesce(a.valor, 0), 'acrescimo_motivo', a.motivo)
                    else to_jsonb(g) || jsonb_build_object('cheio', null, 'descontos', null, 'bonus', null, 'premio', null, 'acrescimo', null, 'acrescimo_motivo', null,
                    'metas', (select coalesce(jsonb_agg(x || '{"valor": null}' order by n), '[]') from jsonb_array_elements(g.metas) with ordinality k(x, n))) end order by g.nome, g.unidade, g.matricula), '[]')
            from gente g left join fechamento_folha.premio_acrescimos a on a.competencia = c.competencia and a.matricula = g.matricula and a.unidade = g.unidade
           where v_todas or g.matricula = any(v_sub)),
         (select coalesce(jsonb_agg(jsonb_build_object('unidade', r.unidade, 'valor_ponto', case when v_valor then r.valor_ponto end, 'pct_min', r.pct_min, 'pct_max', r.pct_max, 'pedidos', f.pedidos,
                    'departamentos', (select coalesce(jsonb_agg(jsonb_build_object('departamento', t.departamento, 'metas', t.metas) order by t.departamento), '[]') from metas t where t.unidade = r.unidade)) order by r.unidade), '[]')
            from (select x.unidade, x.valor_ponto, x.pct_min, x.pct_max from fechamento_folha.premio_regras x where x.competencia = c.competencia
                  union all select distinct i.unidade, null::numeric, null::numeric, null::numeric from importado i where i.competencia = c.competencia) r
            left join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = r.unidade),
         (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
            from fechamento_folha.competencias k where k.competencia >= '2027-01' or k.competencia in (select i.competencia from importado i)),
         v_calc or exists (select 1 from foto)
    into v_pessoas, v_unid, v_meses, v_det;
  if not v_calc and v_unid = '[]' then raise exception 'O prêmio deste mês ainda não foi importado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor, 'calculado', v_calc, 'detalhado', v_det,
    'editar',       v_aberta and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio'), false),
    'acrescimo_editar', v_aberta and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio'), false),
    'editar_regra', v_aberta and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-regra-premio'), false),
    'meses', v_meses,
    'limites', (select jsonb_build_object('faltas_zera', r.faltas_zera, 'atestados_desconta', r.atestados_desconta, 'atestados_zera', r.atestados_zera)
                  from fechamento_folha.premio_regras r where r.competencia = c.competencia limit 1),
    'regra_historica', (select coalesce(jsonb_agg(jsonb_build_object(
                    'unidade', h.unidade, 'departamento', h.departamento, 'tipo', h.tipo, 'nome', h.nome,
                    'condicao', h.condicao, 'nivel', h.nivel, 'fonte', h.fonte, 'comparacao', h.comparacao,
                    'ponto', case when v_valor then h.valor_ponto_calculo end,
                    'ponto_planilha', case when v_valor then h.valor_ponto_aba end,
                    'valor', case when v_valor then h.valor_calculo end,
                    'valor_planilha', case when v_valor then h.valor_aba end,
                    'outros', case when v_valor then h.outros_valores end)
                    order by h.unidade, h.departamento nulls first, h.ordem, h.id), '[]')
                  from fechamento_folha.premio_regra_historico h
                 where h.competencia = c.competencia and h.quadro = 1
                   and h.competencia >= '2024-06' and h.chave is distinct from 'pedidos_budget'),   -- o resto é só do Controle de vendas
    'controle_vendas', (select coalesce(jsonb_agg(to_jsonb(v) order by v.competencia, v.unidade), '[]') from fechamento_folha.controle_vendas(v_ano) v),
    'unidades', v_unid,
    'orcamento', (select coalesce(jsonb_agg(jsonb_build_object('competencia', q.competencia, 'unidade', q.unidade, 'orcado', q.orcado, 'minimo', q.minimo, 'maximo', q.maximo) order by q.competencia, q.unidade), '[]')
                    from fechamento_folha.meta_pedidos q where left(q.competencia, 4)::integer between v_ano - 1 and v_ano + 1),
    'pessoas', v_pessoas,
    'pendencias', (select coalesce(jsonb_agg(to_jsonb(p) order by p.tipo, p.nome), '[]')
                     from fechamento_folha.pendencias_premio(c.competencia, case when not v_todas then v_sub end) p where v_calc and not c.fechada));
end $$;

do $depois$
declare f record;
begin
  select p.prosecdef, p.provolatile, p.proconfig, has_function_privilege('authenticated', p.oid, 'execute') as logado, has_function_privilege('anon', p.oid, 'execute') as sem_login
    into f from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_premiacao(text)');
  if not (f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=fechamento_folha, tata_plus, public'] and f.logado and not f.sem_login) then
    raise exception 'As permissões de folha_premiacao não ficaram como antes: nada foi mudado.';
  end if;
  if (select has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute') from pg_proc p where p.oid = 'fechamento_folha.controle_vendas(integer)'::regprocedure) then
    raise exception 'controle_vendas ficou aberta para a página: nada foi mudado.';
  end if;
end $depois$;
