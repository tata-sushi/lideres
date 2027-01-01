-- Folha de Pagamento, Gorjeta: a diferença entre o serviço do sistema (o do Faturamento) e a soma dos dias passa a ser cadastrada na página, com a justificativa.
-- É o valor que já existia em faturamento_mes.provisao: negativo desconta, positivo soma. Ele é dividido por igual entre os dias em que a loja funcionou (regra do usuário, 01/01/2027).
-- Até dezembro/2026 nada muda. De janeiro/2027 em diante, o positivo também entra por igual em cada dia, e não mais para quem estava na divisão no último dia.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que as telas mostram hoje.
do $antes$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.desconto_dia(text)', '32324a64de304688190596f665c668f5'),
                 ('fechamento_folha.gorjeta_pessoa(text)', '2a7c1b1b9a706c9aa622aa950b1ad0ca'),
                 ('tata_plus.folha_gorjeta(text)', 'd3578cd79cf854e73ebcbb1e4403e3e2')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  if exists (select 1 from fechamento_folha.faturamento_mes f where f.competencia >= '2027-01' and f.provisao <> 0) then raise exception 'Já há provisão de janeiro/2027 em diante: rever antes de aplicar.'; end if;
  perform set_config('lock_timeout', '5s', true);     -- com alguém gravando, desiste em vez de segurar a página
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.gorjeta', (select md5(string_agg((x.g || jsonb_build_object(
            'unidades', (select coalesce(jsonb_agg(u - '{servico,lancado,diferenca,motivo}'::text[] order by n), '[]') from jsonb_array_elements(x.g -> 'unidades') with ordinality y(u, n)),
            'lancaveis', (select coalesce(jsonb_agg(l - 'unidades' order by n), '[]') from jsonb_array_elements(x.g -> 'lancaveis') with ordinality y(l, n))))::text, '|' order by x.competencia))
            from (select k.competencia, tata_plus.folha_gorjeta(k.competencia) as g from fechamento_folha.competencias k where k.competencia >= '2024-01') x), true);
  perform set_config('folha.conta', (select md5(string_agg(to_jsonb(q)::text, '|' order by k.competencia, q.unidade, q.matricula)) from fechamento_folha.competencias k cross join lateral fechamento_folha.gorjeta_pessoa(k.competencia) q where k.competencia >= '2024-01'), true);
  perform set_config('folha.outras', md5(concat(tata_plus.folha_faturamento(), tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_fechamento())), true);
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- ───────────── 1) A conta ─────────────
-- A de antes. De janeiro/2027 em diante, vale também para a diferença positiva: sai negativa daqui, e o dia aumenta.
-- No mês aberto, conta os dias lançados e os que faltam até o fim do período (em Pinheiros, sem as segundas). No fim, são só os dias lançados: a soma das partes é o valor cadastrado.
create or replace function fechamento_folha.desconto_dia(p_competencia text)
returns table (unidade text, valor numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select f.unidade, -f.provisao / (l.dias + n.dias)
    from fechamento_folha.competencias c
    join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and (f.provisao < 0 or f.provisao > 0 and c.competencia >= '2027-01')
    cross join lateral (select max(g.data) as ultimo, count(*) as dias
                          from fechamento_folha.gorjeta_dia g where g.unidade = f.unidade and g.data between c.inicio and c.fim) l
    cross join lateral (select count(*) as dias from generate_series(l.ultimo + 1, c.fim, interval '1 day') d
                         where not (f.unidade = 'Pinheiros' and extract(isodow from d::date) = 1)) n
   where c.competencia = p_competencia and l.dias > 0;
$$;

-- A de antes. O adiantamento por quem estava no último dia fica só para novembro/2026, como foi pago.
create or replace function fechamento_folha.gorjeta_pessoa(p_competencia text)
returns table (matricula text, unidade text, gorjeta numeric, provisao numeric)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  ap as materialized (select a.matricula, a.unidade, a.data, a.pontos from fechamento_folha.apuracao(p_competencia) a),
  loja as (                                           -- fica: a parte que vai para a equipe, depois da retenção
    select f.unidade, 1 - f.retencao_pct / 100 as fica, round(coalesce(f.repique, 0) * (1 - f.retencao_pct / 100), 2) as repique, f.provisao
      from fechamento_folha.faturamento_mes f where f.competencia = p_competencia and f.retencao_pct is not null
  ),
  adiantado as (                                      -- provisão positiva até dezembro/2026: dividida por quem estava na divisão no último dia do período
    select a.matricula, a.unidade, round(l.provisao * l.fica * a.pontos / nullif(sum(a.pontos) over (partition by a.unidade), 0), 6) as valor
      from mes join ap a on a.data = mes.fim join loja l on l.unidade = a.unidade and l.provisao > 0 and p_competencia < '2027-01'
  ),
  dia as (                                            -- o que cada dia lançado tem para dividir, e entre quantos pontos
    select g.unidade, g.data, s.pontos, (g.valor - coalesce(x.valor, 0)) * l.fica as liquido
      from mes
      join fechamento_folha.gorjeta_dia g on not mes.gravado and g.data between mes.inicio and mes.fim
      join loja l on l.unidade = g.unidade
      join (select a.unidade, a.data, sum(a.pontos) as pontos from ap a group by a.unidade, a.data) s on s.unidade = g.unidade and s.data = g.data and s.pontos > 0
      left join fechamento_folha.desconto_dia(p_competencia) x on x.unidade = g.unidade
  ),
  unid as (                                           -- total a dividir na unidade; o repique sai pelos pontos do mês
    select l.unidade, l.repique / sum(d.pontos) as repique_ponto,
           round(round(coalesce(sum(d.liquido) + l.repique, 0) + case when exists (select 1 from adiantado v where v.unidade = l.unidade and v.valor > 0) then l.provisao * l.fica else 0 end, 6), 2) as total
      from loja l left join dia d on d.unidade = l.unidade group by l.unidade, l.fica, l.repique, l.provisao
  ),
  conta as (
    select a.matricula, a.unidade, sum(a.pontos * (d.liquido / d.pontos + u.repique_ponto)) as valor
      from ap a join dia d on d.unidade = a.unidade and d.data = a.data join unid u on u.unidade = a.unidade group by a.matricula, a.unidade
  ),
  pessoa as (
    select q.matricula, q.unidade, v.valor as provisao, round(round(coalesce(c.valor, 0) + coalesce(v.valor, 0), 6), 2) as valor,
           row_number() over (partition by q.unidade order by coalesce(c.valor, 0) + coalesce(v.valor, 0) >= 1 desc, btrim(p.nome) desc, q.matricula desc) = 1 as ultima
      from (select distinct a.matricula, a.unidade from mes join ap a on not mes.gravado) q
      join tata_plus.profiles p on p.matricula = q.matricula
      left join conta c on c.matricula = q.matricula and c.unidade = q.unidade
      left join adiantado v on v.matricula = q.matricula and v.unidade = q.unidade
  )
  select r.matricula, r.unidade, r.gorjeta, v.valor
    from fechamento_folha.resultado_mes r
    left join adiantado v on v.matricula = r.matricula and v.unidade = r.unidade
   where r.competencia = p_competencia and (r.ponto_gorjeta > 0 or r.ponto_premio is null)
  union all
  select p.matricula, p.unidade, p.valor + case when p.ultima then coalesce(u.total, 0) - sum(p.valor) over (partition by p.unidade) else 0 end, p.provisao
    from pessoa p left join unid u on u.unidade = p.unidade;
$$;

-- ───────────── 2) A justificativa ─────────────
alter table fechamento_folha.faturamento_mes
  add column provisao_motivo text,
  add constraint faturamento_mes_provisao_motivo check (
    (provisao_motivo is null or coalesce(provisao, 0) <> 0 and btrim(provisao_motivo) <> '')
    and (competencia < '2027-01' or coalesce(provisao, 0) = 0 or provisao_motivo is not null));

-- ───────────── 3) A página ─────────────
-- A de antes, com quatro campos a mais em unidades[]: servico (o do Faturamento), lancado (a soma dos dias como foram lançados), diferenca (negativa desconta) e motivo.
-- lancaveis[] traz o mesmo cadastro em cada mês aberto, para a janela de lançar. dias[].valor já vem com a parte do dia.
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
  desconto as (select * from fechamento_folha.desconto_dia(c.competencia)),   -- a diferença do mês: a parte de cada dia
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
    'lancaveis', (select coalesce(jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim,
                            'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'servico', case when v_valor then f.servico end, 'diferenca', case when v_valor then f.provisao end, 'motivo', case when v_valor then f.provisao_motivo end) order by f.unidade), '[]')
                                           from fechamento_folha.faturamento_mes f where f.competencia = k.competencia and f.unidade in ('Itaim', 'Pinheiros'))) order by k.competencia), '[]')
                    from fechamento_folha.competencias k where fechamento_folha.gorjeta_lancavel(k.competencia)),
    'lancados', (select coalesce(jsonb_agg(jsonb_build_object('unidade', g.unidade, 'data', g.data, 'valor', case when v_valor then g.valor end) order by g.data), '[]')
                   from fechamento_folha.gorjeta_dia g join fechamento_folha.competencias k on g.data between k.inicio and k.fim
                  where fechamento_folha.gorjeta_lancavel(k.competencia)),
    -- até fevereiro/2025 o valor do dia já inclui o repique
    'unidades', (select coalesce(jsonb_agg(jsonb_build_object('unidade', f.unidade, 'retencao', f.retencao_pct,
                          'repique', case when v_valor then case when c.competencia > '2025-02' then coalesce(f.repique, 0) else 0 end end,
                          'provisao', case when v_valor and f.provisao > 0 and c.competencia < '2027-01' then f.provisao end,
                          'desconto', case when v_valor and f.provisao < 0 then f.provisao end,
                          'servico', case when v_valor then f.servico end,
                          'lancado', case when v_valor then (select sum(g.valor) from fechamento_folha.gorjeta_dia g where g.unidade = f.unidade and g.data between c.inicio and c.fim) end,
                          'diferenca', case when v_valor then f.provisao end, 'motivo', case when v_valor then f.provisao_motivo end) order by f.unidade), '[]')
                   from fechamento_folha.faturamento_mes f where f.competencia = c.competencia and f.unidade in ('Itaim', 'Pinheiros')),
    'dias', v_dias, 'pessoas', v_pessoas, 'excecoes', v_exc, 'pendencias', v_pend);
end $$;

-- Grava, troca ou apaga (valor vazio ou zero, sem justificativa) a diferença de um mês aberto. Quem fez e quando ficam no registro geral.
create function tata_plus.folha_gorjeta_diferenca_salvar(p_competencia text, p_unidade text, p_valor numeric, p_motivo text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_valor  numeric := nullif(round(p_valor, 2), 0);   -- negativo desconta dos dias, positivo soma
  v_motivo text    := nullif(btrim(p_motivo), '');
begin
  if not tata_plus.pode_botao('governanca-kpis-rh-folha::nova-gorjeta') then
    raise exception 'Você não tem permissão para lançar a gorjeta.' using errcode = '42501';
  end if;
  if not tata_plus.pode_ver_valores('folha') then
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if p_unidade is null or p_unidade not in ('Itaim', 'Pinheiros') then raise exception 'Só Itaim e Pinheiros repartem gorjeta.'; end if;
  if v_valor is not null and v_motivo is null then raise exception 'Escreva a justificativa da diferença.'; end if;
  if v_valor is null and v_motivo is not null then raise exception 'Informe o valor da diferença.'; end if;
  if length(v_motivo) > 200 then raise exception 'A justificativa pode ter até 200 letras.'; end if;
  if not fechamento_folha.gorjeta_lancavel(p_competencia) then
    raise exception 'Este mês já foi pago, está fechado ou está com a etapa Gorjeta concluída.';
  end if;
  insert into fechamento_folha.faturamento_mes as f (competencia, unidade, provisao, provisao_motivo) values (p_competencia, p_unidade, v_valor, v_motivo)
  on conflict (competencia, unidade) do update set provisao = excluded.provisao, provisao_motivo = excluded.provisao_motivo;
  -- a parte de cada dia não pode passar da média dos dias lançados: seria erro de digitação, e a gorjeta ficaria negativa
  if exists (select 1 from fechamento_folha.competencias c join fechamento_folha.desconto_dia(c.competencia) x on x.unidade = p_unidade
              where c.competencia = p_competencia and x.valor >= (select avg(g.valor) from fechamento_folha.gorjeta_dia g where g.unidade = p_unidade and g.data between c.inicio and c.fim)) then
    raise exception 'O desconto é maior que a gorjeta dos dias lançados. Confira o valor.';
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function tata_plus.folha_gorjeta_diferenca_salvar(text, text, numeric, text) from public, anon;
grant execute on function tata_plus.folha_gorjeta_diferenca_salvar(text, text, numeric, text) to authenticated;

-- Nenhuma diferença nova foi cadastrada: todas as telas têm de sair iguais, tirando os campos novos.
do $iguais$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  if (select md5(string_agg((x.g || jsonb_build_object(
            'unidades', (select coalesce(jsonb_agg(u - '{servico,lancado,diferenca,motivo}'::text[] order by n), '[]') from jsonb_array_elements(x.g -> 'unidades') with ordinality y(u, n)),
            'lancaveis', (select coalesce(jsonb_agg(l - 'unidades' order by n), '[]') from jsonb_array_elements(x.g -> 'lancaveis') with ordinality y(l, n))))::text, '|' order by x.competencia))
            from (select k.competencia, tata_plus.folha_gorjeta(k.competencia) as g from fechamento_folha.competencias k where k.competencia >= '2024-01') x) is distinct from current_setting('folha.gorjeta')
     or (select md5(string_agg(to_jsonb(q)::text, '|' order by k.competencia, q.unidade, q.matricula)) from fechamento_folha.competencias k cross join lateral fechamento_folha.gorjeta_pessoa(k.competencia) q where k.competencia >= '2024-01') is distinct from current_setting('folha.conta')
     or md5(concat(tata_plus.folha_faturamento(), tata_plus.folha_premio_gorjeta(null, 99), tata_plus.folha_fechamento())) is distinct from current_setting('folha.outras') then raise exception 'Alguma tela mudou. Nada foi aplicado.'; end if;
  perform set_config('request.jwt.claims', '', true);
  select string_agg(x.oid::regprocedure::text, ', ') into v from pg_proc x
   where (x.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', x.oid, 'execute') or has_function_privilege('authenticated', x.oid, 'execute')))
      or (x.oid in ('tata_plus.folha_gorjeta(text)'::regprocedure, 'tata_plus.folha_gorjeta_diferenca_salvar(text,text,numeric,text)'::regprocedure)
          and (has_function_privilege('anon', x.oid, 'execute') or not has_function_privilege('authenticated', x.oid, 'execute')));
  if v is not null then raise exception 'Acesso errado em: %. Nada foi aplicado.', v; end if;
end $iguais$;
