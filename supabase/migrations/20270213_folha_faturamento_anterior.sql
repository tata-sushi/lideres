-- Folha de Pagamento, aba Faturamento: os meses de abril/2018 a dezembro/2023 passam a caber em faturamento_mes, com a unidade Mooca.
-- São histórico, só do faturamento. A folha continua começando em janeiro/2024: antes disso não há base, gorjeta, prêmio nem fechamento, e nenhuma outra tela mostra esses meses.
-- Só estrutura: os meses e os números entram depois, direto no banco.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que as telas mostram hoje.
do $antes$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.competencia_aberta(text)', 'ba18f0cf2e8cceae294e6e13bb288317'),
                 ('fechamento_folha.travar_mes_fechado()', '4f814502369ec6a6d9fc53801f42810d'),
                 ('fechamento_folha.gorjeta_lancavel(text)', 'e2a1ff8e66142dc559918f3f79888903'),
                 ('tata_plus.folha_faturamento()', '98f1a97cfb2581010fd67f2491d378aa'),
                 ('tata_plus.folha_gorjeta(text)', 'e9b57dd26812a9f990f19b5dd84719c5'),
                 ('tata_plus.folha_premio_gorjeta(text,integer)', 'a7aa180db29a8d099667e00af3c674b2')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  if exists (select 1 from fechamento_folha.competencias c where c.competencia < '2024-01') then raise exception 'Já há mês antes de janeiro/2024: rever antes de aplicar.'; end if;
  perform set_config('lock_timeout', '5s', true);     -- com alguém gravando, desiste em vez de segurar a página
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', md5(concat(tata_plus.folha_faturamento(), tata_plus.folha_gorjeta(), tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_premiacao(), tata_plus.folha_fechamento())), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- ───────────── 1) Nenhuma outra parte da folha aceita esses meses ─────────────
-- A de antes. Mês antes de janeiro/2024 não é mês da folha: para gravar, é como se não existisse.
create or replace function fechamento_folha.competencia_aberta(p_competencia text)
returns boolean
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_fechada boolean;
begin
  select c.fechada into v_fechada
    from fechamento_folha.competencias c
   where c.competencia = p_competencia
     for share;
  return p_competencia >= '2024-01' and coalesce(not v_fechada, false);              -- mês que não existe também não aceita gravação
end $$;

-- A de antes. A exceção é o faturamento: a tabela dele aceita os meses de antes de janeiro/2024, gravados direto no banco. Pela página, não.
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
  if not (fechamento_folha.competencia_aberta(new.competencia) or (tg_table_name = 'faturamento_mes' and new.competencia < '2024-01')) then
    raise exception 'O mês % está fechado ou não existe.', new.competencia;
  end if;
  return new;
end $$;

-- A de antes, de janeiro/2024 em diante.
create or replace function fechamento_folha.gorjeta_lancavel(p_competencia text)
returns boolean
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select exists (select 1 from fechamento_folha.competencias c where c.competencia = p_competencia and c.competencia >= '2024-01' and not c.fechada)
     and not exists (select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'gorjeta' and e.concluida)
     and not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = p_competencia and r.origem = 'importado');
$$;

-- ───────────── 2) As telas ─────────────
-- A de antes. Os números trazem também os meses antigos; a lista deles vem à parte, em meses_anteriores, para não virarem opção de mês na página.
create or replace function tata_plus.folha_faturamento()
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_valor boolean := tata_plus.pode_ver_valores('folha');
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    've_valores', v_valor,
    'meses', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim, 'fechada', c.fechada) order by c.competencia), '[]'::jsonb)
                from fechamento_folha.competencias c where c.competencia >= '2024-01'),
    'meses_anteriores', (select coalesce(jsonb_agg(jsonb_build_object('competencia', c.competencia, 'inicio', c.inicio, 'fim', c.fim) order by c.competencia), '[]'::jsonb)
                           from fechamento_folha.competencias c where c.competencia < '2024-01'),
    'numeros', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'competencia', x.competencia, 'unidade', x.unidade, 'pedidos', x.pedidos, 'retencao', x.retencao_pct,
               'pct', round(x.serv / nullif(x.salao, 0) * 100, 2),
               'bruto',    case when v_valor then x.bruto end,
               'liquido',  case when v_valor then x.liquido end,
               'salao',    case when v_valor then x.salao end,
               'servico',  case when v_valor then x.serv end,
               'servMes',  case when v_valor then x.servico end,
               'repique',  case when v_valor then x.repique end,
               'servRep',  case when v_valor then x.serv + coalesce(x.repique, 0) end,
               'total',    case when v_valor then round((x.serv + coalesce(x.repique, 0)) * (1 - x.retencao_pct / 100), 2) end)
             order by x.competencia, x.unidade), '[]'::jsonb)
        from (select f.*,
                     -- serviço do mês informado; se não houver, a soma dos dias lançados na Gorjeta
                     coalesce(f.servico, (select sum(g.valor) from fechamento_folha.gorjeta_dia g
                                           where g.unidade = f.unidade and g.data between c.inicio and c.fim)) as serv
                from fechamento_folha.faturamento_mes f
                join fechamento_folha.competencias c using (competencia)
               -- mês em que ninguém lançou nada (só a retenção copiada do anterior) não aparece: a aba abre no último mês com números
               where num_nonnulls(f.bruto, f.liquido, f.salao, f.servico, f.repique, f.pedidos, f.provisao) > 0
                  or f.retencao_pct is distinct from (select a.retencao_pct from fechamento_folha.faturamento_mes a
                                                       where a.unidade = f.unidade and a.competencia < f.competencia and a.retencao_pct is not null order by a.competencia desc limit 1)) x));
end $$;

-- A de antes, de janeiro/2024 em diante.
create or replace function tata_plus.folha_gorjeta(p_competencia text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_todas   boolean := coalesce(dp_rh.ferias_eh_rh(tata_plus.minha_matricula()), false);   -- admin e RH veem todas as pessoas; os demais, a própria equipe
  v_sub     text[]  := tata_plus.minha_subarvore();
  v_valor   boolean := coalesce(tata_plus.pode_ver_valores('folha'), false);
  v_calc    boolean;                                  -- mês aberto: a conta sai do cadastro
  v_dias    jsonb;
  v_exc     jsonb;
  v_pessoas jsonb;
  v_pend    jsonb   := '[]';
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  select * into c from fechamento_folha.competencias k
   where k.competencia = coalesce(p_competencia, (select fechamento_folha.mes_do_dia(max(g.data)) from fechamento_folha.gorjeta_dia g),
                                  (select max(m.competencia) from fechamento_folha.competencias m)) and k.competencia >= '2024-01';
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_calc := not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia);

  with ap as materialized (select * from fechamento_folha.apuracao(c.competencia)),
  desconto as (select * from fechamento_folha.desconto_dia(c.competencia)),   -- provisão negativa: sai de cada dia
  gente as (
    select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_gorjeta as pontos, r.admissao, r.demissao
      from fechamento_folha.resultado_mes r where r.competencia = c.competencia and (r.ponto_gorjeta > 0 or r.ponto_premio is null)   -- quem só tem prêmio não entra aqui
    union all
    (select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.pontos, e.admissao, e.demissao
       from fechamento_folha.equipe_gorjeta(c.competencia) e where v_calc and e.pontos > 0 order by e.matricula, e.unidade, e.inicio desc)
  )
  select (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor - coalesce(x.valor, 0) end,
                                                       'desconto', case when v_valor then x.valor end, 'pontos', coalesce(s.pontos, 0)) order by g.data, g.unidade), '[]')
            from fechamento_folha.gorjeta_dia g
            left join desconto x on x.unidade = g.unidade
            left join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data
           where g.data between c.inicio and c.fim),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', a.matricula, 'unidade', a.unidade, 'data', a.data, 'codigo', a.codigo,
                                                       'pontos', a.pontos, 'origem', a.origem, 'motivo', a.motivo) order by a.matricula, a.unidade, a.data), '[]')
            from ap a where (a.codigo <> 'P' or a.origem is not null) and (v_todas or a.matricula = any(v_sub))),
         (select coalesce(jsonb_agg(jsonb_build_object('matricula', q.matricula, 'nome', q.nome, 'unidade', q.unidade, 'departamento', q.departamento, 'cargo', q.cargo,
                                                       'pontos', q.pontos, 'gorjeta', case when v_valor then p.gorjeta end, 'provisao', case when v_valor then p.provisao end,
                                                       'admissao', q.admissao, 'demissao', q.demissao) order by q.departamento, q.nome, q.matricula, q.unidade), '[]')
            from gente q left join fechamento_folha.gorjeta_pessoa(c.competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
           where v_todas or q.matricula = any(v_sub))
    into v_dias, v_exc, v_pessoas;
  if v_calc then
    select coalesce(jsonb_agg(to_jsonb(q) order by q.tipo, q.nome), '[]') into v_pend
      from fechamento_folha.pendencias_gorjeta(c.competencia, case when v_todas then null else coalesce(v_sub, '{}') end) q;
  end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'calculado', v_calc or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia and r.origem = 'calculado'),
    'editar_presenca', coalesce(v_calc and fechamento_folha.gorjeta_lancavel(c.competencia) and tata_plus.pode_botao('governanca-kpis-rh-folha::editar-presenca'), false),
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss) order by k.competencia)
                from fechamento_folha.competencias k   -- FGTS e INSS em %, os que valiam no fim do período: a mesma regra da folha_premio_gorjeta
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true where k.competencia >= '2024-01'),
    -- dias que a página pode lançar ou corrigir
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim) order by k.competencia), '[]')
                    from fechamento_folha.competencias k where fechamento_folha.gorjeta_lancavel(k.competencia)),
    'lancados', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end) order by g.data), '[]')
                   from fechamento_folha.gorjeta_dia g join fechamento_folha.competencias k on g.data between k.inicio and k.fim
                  where fechamento_folha.gorjeta_lancavel(k.competencia)),
    -- até fevereiro/2025 o valor do dia já inclui o repique
    'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'retencao', f.retencao_pct,
                          'repique', case when v_valor then case when c.competencia > '2025-02' then coalesce(f.repique, 0) else 0 end end,
                          'provisao', case when v_valor and f.provisao > 0 then f.provisao end,
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end) order by f.unidade), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- A de antes, de janeiro/2024 em diante.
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
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null)) order by k.competencia)
                from fechamento_folha.competencias k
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

-- Hoje não há mês antigo: tudo tem de sair igual, menos a lista nova, que nasce vazia.
do $iguais$
declare f jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  f := tata_plus.folha_faturamento();
  if md5(concat(f - 'meses_anteriores', tata_plus.folha_gorjeta(), tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_premiacao(), tata_plus.folha_fechamento())) is distinct from current_setting('folha.antes')
     or f -> 'meses_anteriores' is distinct from '[]' then raise exception 'Alguma tela mudou. Nada foi aplicado.'; end if;
  perform set_config('request.jwt.claims', '', true);
end $iguais$;

-- ───────────── 3) As tabelas ─────────────
-- Por último, para prender as duas só no fim.
alter table fechamento_folha.faturamento_mes
  drop constraint faturamento_mes_unidade,
  add constraint faturamento_mes_unidade check (unidade in ('Itaim', 'Pinheiros', 'Poke - Pinheiros', 'Mooca'));

-- Mês antes de janeiro/2024 fica aberto: fechado, ele travaria a unidade de quem já trabalhava aqui (travar_lotacao_fechada).
alter table fechamento_folha.competencias
  add constraint competencias_antes_da_folha check (competencia >= '2024-01' or not fechada);

-- Um ensaio com meses antigos inventados, desfeito no fim: só a aba Faturamento pode mudar.
do $depois$
declare v text; f jsonb; g jsonb; v_n integer; v_erro text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  f := tata_plus.folha_faturamento();
  begin
    insert into fechamento_folha.competencias (competencia, inicio, fim)
    select to_char(d, 'YYYY-MM'), (d - interval '1 month')::date + 20, d::date + 19 from generate_series(timestamp '2018-04-01', '2023-12-01', '1 month') d;
    insert into fechamento_folha.faturamento_mes (competencia, unidade, bruto, liquido, pedidos) select c.competencia, u, 1000, 900, 10 from fechamento_folha.competencias c cross join unnest(array['Itaim', 'Mooca']) u where c.competencia < '2024-01';
    get diagnostics v_n = row_count;
    g := tata_plus.folha_faturamento();
    if v_n <> 138 or jsonb_array_length(g -> 'meses_anteriores') <> 69 or g -> 'meses' <> f -> 'meses' or jsonb_array_length(g -> 'numeros') <> jsonb_array_length(f -> 'numeros') + 138
       or (select jsonb_agg(x order by n) from jsonb_array_elements(g -> 'numeros') with ordinality k(x, n) where x ->> 'competencia' >= '2024-01') is distinct from (select jsonb_agg(x order by n) from jsonb_array_elements(f -> 'numeros') with ordinality k(x, n)) then v_erro := 'faturamento';
    elsif md5(concat(f - 'meses_anteriores', tata_plus.folha_gorjeta(), tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_premiacao(), tata_plus.folha_fechamento())) is distinct from current_setting('folha.antes') then v_erro := 'outra tela';
    elsif fechamento_folha.competencia_aberta('2019-05') or fechamento_folha.gorjeta_lancavel('2019-05') then v_erro := 'mês antigo aberto para a folha';
    end if;
    raise exception using errcode = 'ENSA1', message = 'desfaz';
  exception when sqlstate 'ENSA1' then null;
  end;
  if v_erro is not null then raise exception 'O ensaio com os meses antigos não saiu como devia: %. Nada foi aplicado.', v_erro; end if;
  if exists (select 1 from fechamento_folha.competencias c where c.competencia < '2024-01') then raise exception 'O ensaio não foi desfeito.'; end if;
  perform set_config('request.jwt.claims', '', true);
  select string_agg(x.oid::regprocedure::text, ', ') into v from pg_proc x
   where (x.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', x.oid, 'execute') or has_function_privilege('authenticated', x.oid, 'execute')))
      or (x.oid in ('tata_plus.folha_faturamento()'::regprocedure, 'tata_plus.folha_gorjeta(text)'::regprocedure, 'tata_plus.folha_premio_gorjeta(text,integer)'::regprocedure)
          and (has_function_privilege('anon', x.oid, 'execute') or not has_function_privilege('authenticated', x.oid, 'execute')));
  if v is not null then raise exception 'Acesso errado em: %. Nada foi aplicado.', v; end if;
end $depois$;
