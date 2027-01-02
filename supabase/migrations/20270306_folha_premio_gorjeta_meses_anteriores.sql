-- Folha de Pagamento, Prêmio + Gorjeta: os meses de abril/2018 a dezembro/2023. Pedido do usuário (02/01/2027): trazer todas as competências que existem.
-- Esses meses são uma foto: saem de resultado_mes e, nos encargos, de gorjeta_encargos_historico. O que não existe vem nulo. Só a data de saída é automática, da mesma origem da aba Evolução.
-- Eles chegam à parte, em meses_anteriores. De janeiro/2024 em diante, a resposta é a de antes, mais essa lista.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que a aba recebe hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_premio_gorjeta(text,integer)')) is distinct from 'c244817e31d96ebf2a3ca91f63218cc5' then raise exception 'folha_premio_gorjeta mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), ''), true);
  perform set_config('folha.pg_antes', case when nullif(current_setting('request.jwt.claims', true), '') is null then '' else (select md5(string_agg(tata_plus.folha_premio_gorjeta(k.competencia, k.n)::text, '|' order by k.competencia, k.n)) from (select c.competencia, 2 as n from fechamento_folha.competencias c where c.competencia >= '2024-01' union all select max(c.competencia), 999 from fechamento_folha.competencias c) k) end, true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- A saída de cada matrícula, na mesma origem da aba Evolução: o cadastro e, sem ele, a data guardada da folha. A regra fica só aqui: se a origem mudar, muda num lugar só
create function fechamento_folha.saidas()
returns table(matricula text, saida date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select coalesce(p.matricula, k.matricula), coalesce(p.data_demissao, k.saida::date)
    from (select x.matricula, x.data_demissao from tata_plus.profiles x where x.data_demissao is not null) p
    full join (select x.matricula, x.saida from fechamento_folha.folha_evolucao_matriculas x where length(x.saida) = 10) k on k.matricula = p.matricula;
$$;
revoke all on function fechamento_folha.saidas() from public, anon, authenticated;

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
  v_antes boolean;                                    -- mês de antes de janeiro/2024: só o que está gravado, sem conta nenhuma
  c       fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao())
     and (k.competencia >= '2024-01' or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia));
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_antes := c.competencia < '2024-01';

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', case when v_antes then (select count(distinct r.competencia) from fechamento_folha.resultado_mes r where r.competencia <= c.competencia)
                        else (select count(*) from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia) end,
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null), 'premio_nota', o.nota) order by k.competencia)
                from fechamento_folha.competencias k
                left join fechamento_folha.premio_notas(v_valor, case when not v_todas then v_sub end) o on o.competencia = k.competencia
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true where k.competencia >= '2024-01'),
    -- os de antes, à parte: as outras abas e a tela de hoje não contam com eles. completo verdadeiro: há algo além da gorjeta. Os encargos vêm em cada linha, em R$, e não em %
    'meses_anteriores', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', null, 'inss', null, 'completo', x.completo, 'premio_nota', null) order by k.competencia), '[]')
                           from fechamento_folha.competencias k
                           join (select r.competencia, bool_or(num_nonnulls(r.premio, r.banco_horas, r.bonificacao, r.feriado) > 0) as completo from fechamento_folha.resultado_mes r where r.competencia < '2024-01' group by r.competencia) x on x.competencia = k.competencia),
    'linhas', case when v_antes then (                -- o que foi gravado de cada pessoa. O que não existe vem nulo, e o total soma só o que existe
               select coalesce(jsonb_agg(jsonb_build_object('competencia', r.competencia, 'matricula', r.matricula, 'nome', r.nome, 'unidade', r.unidade, 'departamento', r.departamento, 'cargo', r.cargo,
                                                            'admissao', r.admissao, 'demissao', s.saida, 'pontos', nullif(r.ponto_premio, 0), 'ponto_gorjeta', nullif(r.ponto_gorjeta, 0), 'dias', r.dias, 'dias_periodo', r.dias_periodo, 'mes_pct', r.mes_pct,
                                                            'gorjeta', case when v_valor then r.gorjeta end, 'premio', case when v_valor then r.premio end, 'banco_horas', case when v_valor then r.banco_horas end,
                                                            'bonificacao', case when v_valor then r.bonificacao end, 'total', case when v_valor then r.gorjeta + coalesce(r.premio, 0) + coalesce(r.banco_horas, 0) + coalesce(r.bonificacao, 0) end,
                                                            'feriado', case when v_valor then r.feriado end, 'feriado_minutos', case when v_valor then r.feriado_minutos end,
                                                            'encargos', case when v_valor and h.matricula is not null then jsonb_build_object('fgts', h.fgts, 'inss', h.inss) end) order by r.competencia, r.nome, r.matricula, r.unidade), '[]')
                 from (select distinct x.competencia from fechamento_folha.resultado_mes x where x.competencia <= c.competencia order by x.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 join fechamento_folha.resultado_mes r on r.competencia = m.competencia
                 left join fechamento_folha.saidas() s on s.matricula = r.matricula
                 left join fechamento_folha.gorjeta_encargos_historico h on h.competencia = r.competencia and h.matricula = r.matricula and h.unidade = r.unidade
                where v_todas or r.matricula = any(v_sub))
              else (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', v.demissao, 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end,
                                                            'feriado', case when v_valor then r.feriado end, 'feriado_minutos', case when v_valor then r.feriado_minutos end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia between '2024-01' and c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral fechamento_folha.variavel_pessoa(m.competencia) v
                 left join fechamento_folha.resultado_mes r on r.competencia = m.competencia and r.matricula = v.matricula and r.unidade = v.unidade   -- só pelo feriado, que não entra no total
                where v_todas or v.matricula = any(v_sub)) end,
    'transferencias', case when v_antes then '[]' else (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))) end,
    -- só no mês aberto, de janeiro/2027 em diante: todos do mês, mesmo sem horas a pagar. saldo_real é o que se mostra; saldo, o limite
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'saldo_real', b.saldo_real, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes, 'demissao', b.demissao,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where v_todas or b.matricula = any(v_sub))) end);
end $$;

-- De 2024 em diante, sem a lista nova, tem de sair igual. Nos meses de antes, cada um abre com o que está gravado.
do $depois$
declare v_ruins text;
begin
  if current_setting('folha.pg_antes') <> '' then
    perform set_config('request.jwt.claims', (select json_build_object('role', 'authenticated', 'email', p.email)::text from tata_plus.profiles p where p.status = 'Ativo' and p.perfil = 'admin' and p.email is not null order by p.matricula limit 1), true);
    if (select md5(string_agg((tata_plus.folha_premio_gorjeta(k.competencia, k.n) - 'meses_anteriores')::text, '|' order by k.competencia, k.n)) from (select c.competencia, 2 as n from fechamento_folha.competencias c where c.competencia >= '2024-01' union all select max(c.competencia), 999 from fechamento_folha.competencias c) k) <> current_setting('folha.pg_antes') then raise exception 'Mudou mês de 2024 em diante. Nada foi aplicado.'; end if;
    select string_agg(r.competencia, ', ' order by r.competencia) into v_ruins
      from (select x.competencia, count(*) as n, sum(x.gorjeta + coalesce(x.premio, 0) + coalesce(x.banco_horas, 0) + coalesce(x.bonificacao, 0)) as total from fechamento_folha.resultado_mes x where x.competencia < '2024-01' group by 1) r
      cross join lateral (select count(*) as n, sum((l ->> 'total')::numeric) as total from jsonb_array_elements(tata_plus.folha_premio_gorjeta(r.competencia, 1) -> 'linhas') l where l ->> 'competencia' = r.competencia) t
     where t.n <> r.n or (t.total is not null and t.total <> r.total);
    if v_ruins is not null then raise exception 'Meses que não batem com o gravado: %. Nada foi aplicado.', v_ruins; end if;
    perform set_config('request.jwt.claims', '', true);
  end if;
  if exists (select 1 from unnest(array['anon', 'authenticated']) r where has_function_privilege(r, 'fechamento_folha.saidas()', 'execute')) or has_function_privilege('anon', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_premio_gorjeta(text, integer)', 'execute') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
