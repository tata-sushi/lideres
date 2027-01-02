-- Folha de Pagamento: um lembrete ao lado do mês em que o prêmio teve algo fora das metas. Pedido do usuário (01/01/2027).
-- Novembro/2026 inclui um prêmio pago sem tributação, em folha complementar. As listas de meses da Premiação e da Prêmio + Gorjeta ganham premio_nota: a frase pronta ou nulo.
-- Só acrescenta o campo: nenhum valor, conta ou permissão muda. O valor da frase sai do detalhe gravado, nunca daqui.

-- Para se alguém mudou no banco as funções que este arquivo troca. Depois, guarda o que as duas abas recebem hoje.
do $antes$
declare v_mudou text;
begin
  select string_agg(x.nome, ', ') into v_mudou from (values ('tata_plus.folha_premiacao(text)', '21fcb7b67a895da8d8c7856eb46bdc91'), ('tata_plus.folha_premio_gorjeta(text,integer)', '059e763397fbd33a80bdcf12b7916f58')) x(nome, md5) left join pg_proc p on p.oid = to_regprocedure(x.nome) where md5(p.prosrc) is distinct from x.md5;
  if v_mudou is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_mudou; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), ''), true);
  perform set_config('folha.meses_antes', case when nullif(current_setting('request.jwt.claims', true), '') is null then '' else (select coalesce(md5(string_agg(tata_plus.folha_premiacao(k.competencia)::text, '|' order by k.competencia)), 'nada') from (select r.competencia from fechamento_folha.resultado_mes r where r.competencia in ('2021-06', '2024-01', '2026-11', '2026-12') and r.premio > 0 group by 1) k) || md5(tata_plus.folha_premio_gorjeta('2026-12', 3)::text) end, true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- Os meses com prêmio sem tributação no detalhe. O valor é a soma das pessoas que quem abriu a página vê, e só para quem vê valores.
create function fechamento_folha.premio_notas(p_valor boolean, p_so text[])
returns table(competencia text, nota text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select q.competencia, 'Inclui ' || case when p_valor and q.soma > 0 then 'R$ ' || fechamento_folha.reais(q.soma, true) || ' de ' else '' end || 'prêmio sem tributação'
    from (select f.competencia, sum(x.valor) filter (where p_so is null or f.matricula = any(p_so)) as soma
            from fechamento_folha.premio_mes f cross join lateral jsonb_to_recordset(f.metas) x(nome text, valor numeric)
           where f.metas @> '[{"nome": "Prêmio (sem tributação)"}]' and x.nome = 'Prêmio (sem tributação)' group by f.competencia) q;
$$;
revoke all on function fechamento_folha.premio_notas(boolean, text[]) from public, anon, authenticated;

-- As duas de antes, com premio_nota em cada mês da lista.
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
         (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'premio_nota', o.nota) order by k.competencia)
            from fechamento_folha.competencias k left join fechamento_folha.premio_notas(v_valor, case when not v_todas then v_sub end) o on o.competencia = k.competencia where k.competencia >= '2027-01' or k.competencia in (select i.competencia from importado i)),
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
                    'unidade', h.unidade, 'departamento', h.departamento, 'tipo', h.tipo, 'chave', h.chave, 'nome', h.nome,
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

create or replace function tata_plus.folha_premio_gorjeta(p_competencia text default null, p_meses integer default 13)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub   text[]  := coalesce(tata_plus.minha_subarvore(), '{}');
  v_valor boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao()) and k.competencia >= '2024-01';
  if not found then raise exception 'Mês não encontrado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', (select count(*) from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia),
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null), 'premio_nota', o.nota) order by k.competencia)
                from fechamento_folha.competencias k
                left join fechamento_folha.premio_notas(v_valor, case when not v_todas then v_sub end) o on o.competencia = k.competencia
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true where k.competencia >= '2024-01'),
    'linhas', (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', v.demissao, 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end,
                                                            'feriado', case when v_valor then r.feriado end, 'feriado_minutos', case when v_valor then r.feriado_minutos end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral fechamento_folha.variavel_pessoa(m.competencia) v
                 left join fechamento_folha.resultado_mes r on r.competencia = m.competencia and r.matricula = v.matricula and r.unidade = v.unidade   -- só pelo feriado, que não entra no total
                where v_todas or v.matricula = any(v_sub)),
    'transferencias', (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))),
    -- só no mês aberto, de janeiro/2027 em diante: todos do mês, mesmo sem horas a pagar. saldo_real é o que se mostra; saldo, o limite
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'saldo_real', b.saldo_real, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes, 'demissao', b.demissao,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where v_todas or b.matricula = any(v_sub))) end);
end $$;

-- Sem o campo novo, as duas abas têm de receber o mesmo de antes. E a frase só existe no mês que tem o prêmio sem tributação, com a soma do detalhe.
do $depois$
begin
  if current_setting('folha.meses_antes') <> '' then
    perform set_config('request.jwt.claims', (select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), true);
    if (with sem as (select k.q, k.competencia, j || jsonb_build_object('meses', (select jsonb_agg(x - 'premio_nota' order by n) from jsonb_array_elements(j -> 'meses') with ordinality y(x, n))) as j
                       from (select 1 as q, r.competencia, tata_plus.folha_premiacao(r.competencia) as j from fechamento_folha.resultado_mes r where r.competencia in ('2021-06', '2024-01', '2026-11', '2026-12') and r.premio > 0 group by r.competencia union all select 2, '', tata_plus.folha_premio_gorjeta('2026-12', 3)) k)
        select coalesce((select md5(string_agg(s.j::text, '|' order by s.competencia)) from sem s where s.q = 1), 'nada') || (select md5(s.j::text) from sem s where s.q = 2)) <> current_setting('folha.meses_antes') then raise exception 'Mudou mais do que o campo novo. Nada foi aplicado.'; end if;
    perform set_config('request.jwt.claims', '', true);
  end if;
  if (select count(*) from fechamento_folha.premio_notas(true, null)) <> (select count(distinct f.competencia) from fechamento_folha.premio_mes f where f.metas::text like '%Prêmio (sem tributação)%') or exists (select 1 from fechamento_folha.premio_notas(false, null) n where n.nota <> 'Inclui prêmio sem tributação') then raise exception 'A frase não saiu como devia. Nada foi aplicado.'; end if;
  if exists (select 1 from unnest(array['anon', 'authenticated']) r where has_function_privilege(r, 'fechamento_folha.premio_notas(boolean, text[])', 'execute')) or not has_function_privilege('authenticated', 'tata_plus.folha_premiacao(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute')
     or has_function_privilege('anon', 'tata_plus.folha_premiacao(text)', 'execute') or has_function_privilege('anon', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
