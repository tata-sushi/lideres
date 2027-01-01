-- Folha de Pagamento, Evolução: o que a pessoa recebeu na rescisão aparece no líquido do mês da saída.
-- A folha lança o líquido da rescisão como desconto, porque ele é pago por fora dela. Por isso o mês da saída ficava perto de zero. Agora essa verba sai dos descontos e soma no líquido, como o adiantamento.
-- O mês da rescisão vem da própria folha, e a complementar aparece no mês em que foi lançada. Quem não tem rescisão recebe a mesma resposta de antes.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda a resposta de hoje de cada pessoa com folha.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_evolucao(text)')) is distinct from '96eca644d04b242a89c2f4354fa97038' then raise exception 'folha_evolucao mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from fechamento_folha.folha_evolucao_leitores l join tata_plus.profiles p on p.matricula = l.matricula and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1), ''), true);
  create temp table evolucao_antes on commit drop as
    select x.matricula, tata_plus.folha_evolucao(x.matricula) as g from (select distinct e.matricula from fechamento_folha.folha_extrato_pessoas e where nullif(current_setting('request.jwt.claims', true), '') is not null) x;
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- O cadastro das verbas ganha o grupo rescisão: o que foi pago na rescisão, seja o líquido, o que já tinha sido pago dela ou o adiantamento dela.
alter table fechamento_folha.folha_verbas drop constraint folha_verbas_grupo,
  add constraint folha_verbas_grupo check (grupo = 'fora' or (grupo in ('bruto', 'descontos', 'já pago', 'rescisão', 'abate 13º') and tipo <> 'Informativa'));
update fechamento_folha.folha_verbas set grupo = 'rescisão' where tipo = 'Desconto' and grupo = 'descontos' and nome in ('Líquido da rescisão', 'Adiantamento de rescisão');

-- A de antes, com a rescisão no líquido e, na coluna do mês, o campo rescisao: o tipo (saida ou complementar) e o valor recebido.
create or replace function tata_plus.folha_evolucao(p_matricula text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_colunas jsonb;
  v_linhas  jsonb;
  v_mov     jsonb;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  -- só quem está na liberação da Evolução: ser administrador ou poder ver os valores da folha não basta
  if not exists (select 1 from fechamento_folha.folha_evolucao_leitores l where l.matricula = tata_plus.minha_matricula()) then
    return case when p_matricula is null then '{"ve_valores": false, "pessoas": []}'::jsonb else '{"ve_valores": false, "colunas": [], "linhas": [], "movimentacoes": []}'::jsonb end;
  end if;

  if p_matricula is null then                         -- quem está ativo hoje e tem pelo menos uma folha importada
    return jsonb_build_object('ve_valores', true, 'aviso', null, 'pessoas', (
      select coalesce(jsonb_agg(jsonb_build_object('matricula', p.matricula, 'nome', btrim(p.nome), 'unidade', coalesce(fechamento_folha.unidade_padrao(p.unidade), 'Sem unidade'),
                                                   'departamento', coalesce(nullif(btrim(p.departamento), ''), 'Sem departamento'), 'cargo', p.cargo, 'admissao', p.data_admissao) order by p.nome, p.matricula), '[]')
        from tata_plus.profiles p
       where p.status = 'Ativo' and exists (select 1 from fechamento_folha.folha_extrato_pessoas x where x.matricula = p.matricula)),
      -- quem tem folha e não está ativo: com os dados do cadastro ou, se não estiver nele, os da última folha, como estão lá. Cada matrícula é uma linha
      'desligados', (
      select coalesce(jsonb_agg(jsonb_build_object('matricula', g.matricula, 'nome', g.nome, 'unidade', g.unidade, 'departamento', g.departamento, 'cargo', g.cargo, 'admissao', g.admissao,
                                                   'desligamento', g.desligamento, 'ultima_folha', g.ultima_folha, 'nome_repetido', g.repetido) order by g.chave, g.matricula), '[]')
        from (select q.*, count(*) over (partition by q.chave) > 1 as repetido        -- o mesmo nome em outra matrícula com folha, ativa ou não: quem saiu e voltou
                from (select u.matricula, coalesce(p.status = 'Ativo', false) as ativo, case when p.matricula is null then btrim(u.nome) else btrim(p.nome) end as nome, fechamento_folha.chave_cargo(case when p.matricula is null then u.nome else p.nome end) as chave,
                             case when p.matricula is null then u.unidade else coalesce(fechamento_folha.unidade_padrao(p.unidade), 'Sem unidade') end as unidade,
                             coalesce(nullif(btrim(case when p.matricula is null then u.departamento else p.departamento end), ''), 'Sem departamento') as departamento,
                             case when p.matricula is null then u.cargo else p.cargo end as cargo, case when p.matricula is null then u.admissao else p.data_admissao end as admissao,
                             p.data_demissao as desligamento, u.competencia as ultima_folha
                        from (select distinct on (x.matricula) x.*, a.competencia        -- adiantamento só vale se for a única folha da pessoa
                                from fechamento_folha.folha_extrato_pessoas x join fechamento_folha.folha_extrato_arquivos a on a.id = x.arquivo_id
                               order by x.matricula, a.folha = 'Adiantamento', a.competencia desc, (a.folha = 'Mensal') desc, x.id desc) u
                        left join tata_plus.profiles p on p.matricula = u.matricula) q) g
       where not g.ativo));
  end if;

  with recursive tudo as (                            -- as linhas da pessoa em cada folha: pode haver mais de uma no mês (adiantamento, 13º, duas filiais)
    select a.competencia, a.folha, x.id, x.filial, x.unidade, nullif(btrim(x.cargo), '') as cargo, nullif(x.salario, 0) as salario, coalesce(x.fgts, 0) as fgts, x.situacao, x.liquido as impresso
      from fechamento_folha.folha_extrato_pessoas x
      join fechamento_folha.folha_extrato_arquivos a on a.id = x.arquivo_id
     where x.matricula = p_matricula
  ),
  reg as (                                            -- adiantamento sozinho ainda não é a folha do mês: ele só entra na conta junto com ela
    select t.* from tudo t where exists (select 1 from tudo u where u.competencia = t.competencia and u.folha <> 'Adiantamento')
  ),
  mes as (                                            -- do primeiro ao último mês com folha, sem pular nenhum
    select d.*, d.tem and exists (select 1 from reg where reg.competencia = d.ano_antes) as com_antes, d.tem and exists (select 1 from reg where reg.competencia = d.ano_depois) as com_depois
      from (select to_char(g, 'YYYY-MM') as id, to_char(g, 'YYYY') as ano, (array['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'])[extract(month from g)::integer] || to_char(g, '/YY') as nome,
                   to_char(g - interval '1 month', 'YYYY-MM') as antes, to_char(g - interval '1 year', 'YYYY-MM') as ano_antes, to_char(g + interval '1 year', 'YYYY-MM') as ano_depois,
                   exists (select 1 from reg where reg.competencia = to_char(g, 'YYYY-MM')) as tem
              from generate_series((select min(reg.competencia || '-01')::timestamp from reg), (select max(reg.competencia || '-01')::timestamp from reg), interval '1 month') g) d
  ),
  verba as (                                          -- cada verba com o grupo, o nome e a ordem do cadastro. Sem cadastro, vale o grupo do tipo e o nome da folha
    select r.competencia, coalesce(c.nome, btrim(v.verba)) as nome, c.ordem, coalesce(c.ferias, false) as ferias, v.tipo, v.valor,
           coalesce(c.grupo, case v.tipo when 'Provento' then 'bruto' when 'Desconto' then 'descontos' else 'fora' end) as grupo
      from reg r
      join fechamento_folha.folha_extrato_verbas v on v.pessoa_id = r.id
      left join lateral (select k.* from fechamento_folha.folha_verbas k
                          where k.codigo = v.codigo and k.tipo = v.tipo and (k.folha is null or k.folha = r.folha) order by k.folha nulls last limit 1) c on true
  ),
  saida as (                                          -- os meses de rescisão, pela própria folha: a pessoa está como Demitido ou há a verba que paga a rescisão. O primeiro é o da saída; os outros, complementares
    select z.competencia, row_number() over (order by z.competencia) as n, sum(z.valor) as valor
      from (select r.competencia, r.impresso as valor from reg r where r.folha = 'Mensal' and r.situacao = 'Demitido'
            union all
            select v.competencia, case v.tipo when 'Desconto' then v.valor else - v.valor end from verba v where v.grupo = 'rescisão') z group by z.competencia
  ),
  item as (                                           -- o que entra em Bruto e em Descontos: provento soma, desconto diminui
    select v.competencia, case v.grupo when 'descontos' then 'descontos' else 'bruto' end as linha, v.nome, v.ordem, case v.tipo when 'Provento' then v.valor else - v.valor end as valor
      from verba v where v.grupo in ('bruto', 'descontos', 'abate 13º')
  ),
  parcela as (                                        -- mês a mês, o valor de cada verba e, com a verba nula, o de cada linha
    select i.linha, i.nome as verba, i.competencia, sum(i.valor) as valor from item i group by i.linha, i.nome, i.competencia
    union all
    select x.linha, null, m.id, coalesce(sum(i.valor), 0)
      from mes m
      cross join unnest(array['bruto', 'descontos', 'liquido']) x(linha)
      left join item i on i.competencia = m.id and x.linha in (i.linha, 'liquido')
     where m.tem group by x.linha, m.id
    union all
    select 'fgts', null, r.competencia, sum(r.fgts) from reg r group by r.competencia
  ),
  anual as (                                          -- o ano soma todos os meses, mas só compara os que têm folha nos dois anos
    select p.linha, p.verba, m.ano, sum(p.valor) as valor, sum(p.valor) filter (where m.com_antes) as agora, sum(p.valor) filter (where m.com_depois) as base
      from parcela p join mes m on m.id = p.competencia group by p.linha, p.verba, m.ano
  ),
  celula as (                                         -- o valor da coluna e os dois lados da comparação
    select p.linha, p.verba, p.competencia as coluna, p.valor, p.valor as agora, a.valor as antes
      from parcela p join mes m on m.id = p.competencia
      left join parcela a on a.linha = p.linha and a.verba is not distinct from p.verba and a.competencia = m.antes
    union all
    select y.linha, y.verba, y.ano, y.valor, y.agora, b.base
      from anual y left join anual b on b.linha = y.linha and b.verba is not distinct from y.verba and b.ano::integer = y.ano::integer - 1
  ),
  serie as (                                          -- desconto que aumenta tem variação positiva
    select c.linha, c.verba, jsonb_object_agg(c.coluna, c.valor) as valores, coalesce(jsonb_object_agg(c.coluna, c.pct) filter (where c.pct is not null), '{}') as variacoes,
           coalesce(jsonb_object_agg(c.coluna, case when c.pct > 0 then 'verde' else 'vermelho' end) filter (where c.pct <> 0), '{}') as cores
      from (select z.*, round((z.agora - z.antes) / abs(nullif(z.antes, 0)) * case z.linha when 'descontos' then -100 else 100 end, 1) as pct from celula z) c
     group by c.linha, c.verba
  ),
  media as (                                          -- a média mensal do líquido: o ano inteiro dividido pelos meses com folha. O 13º não é mês à parte: já está em novembro e dezembro
    select y.ano, d.meses, round(y.valor / d.meses, 2) as valor
      from anual y join (select m.ano, count(*) as meses from mes m where m.tem group by m.ano) d on d.ano = y.ano where y.linha = 'liquido' and y.verba is null
  ),
  medias as (                                         -- cada média contra a do ano anterior, com a conta feita sobre os números que aparecem
    select a.ano, a.meses, a.valor, b.ano as contra, round((a.valor - b.valor) / abs(nullif(b.valor, 0)) * 100, 1) as pct from media a left join media b on b.ano::integer = a.ano::integer - 1
  ),
  passo as (select m.id, m.nome, row_number() over (order by m.id) as n from mes m where m.tem),
  estado as (                                         -- a linha que vale em cada mês: a da folha mensal e, com duas filiais, a de destino (a que não é a do mês anterior)
    select p.n, p.id, p.nome, e.filial, e.cargo, e.salario, e.unidade
      from passo p cross join lateral (select r.* from reg r where r.competencia = p.id order by (r.folha = 'Mensal') desc, r.folha = 'Adiantamento', r.id desc limit 1) e where p.n = 1
    union all
    select p.n, p.id, p.nome, e.filial, coalesce(e.cargo, a.cargo), coalesce(e.salario, a.salario),
           case when e.filial = a.filial or (e.filial = 1 and a.filial in (3, 5) and a.id < '2025-05' and p.id >= '2025-05') then a.unidade   -- em maio/2025 a folha juntou as filiais 3 e 5 na 1: ninguém mudou de unidade
                else e.unidade end
      from estado a join passo p on p.n = a.n + 1
      cross join lateral (select r.* from reg r where r.competencia = p.id order by (r.folha = 'Mensal') desc, r.folha = 'Adiantamento', (r.filial <> a.filial) desc, r.id desc limit 1) e
  ),
  troca as (
    select e.*, lag(e.cargo) over w as cargo_antes, lag(e.salario) over w as salario_antes, lag(e.unidade) over w as unidade_antes from estado e window w as (order by e.n)
  ),
  ponto as (                                          -- a pontuação da gorjeta de cada mês, da foto do fechamento. Com duas unidades no mês, a de destino
    select y.*, lag(y.pontos) over (order by y.id) as antes
      from (select distinct on (m.id) m.id, m.nome, r.ponto_gorjeta as pontos
              from mes m join fechamento_folha.resultado_mes r on r.competencia = m.id and r.matricula = p_matricula and r.ponto_gorjeta > 0
              left join troca t on t.id = m.id
             order by m.id, (r.unidade = t.unidade) desc nulls last, r.gorjeta desc, r.ponto_gorjeta desc) y
  ),
  mov as (
    select t.id, t.nome, 1 as ordem, 'Mudança de cargo' as tipo, 'De ' || t.cargo_antes || ' para ' || t.cargo as texto
      from troca t where fechamento_folha.chave_cargo(t.cargo) <> fechamento_folha.chave_cargo(t.cargo_antes)
    union all
    select t.id, t.nome, 2, 'Salário fixo', 'De ' || fechamento_folha.reais(t.salario_antes, true) || ' para ' || fechamento_folha.reais(t.salario, true) ||
           ' (' || case when t.salario > t.salario_antes then '+' else '-' end || replace(trim_scale(round(abs(t.salario / t.salario_antes - 1) * 100, 1))::text, '.', ',') || '%)'
      from troca t where t.salario <> t.salario_antes
    union all
    select p.id, p.nome, 3, 'Pontuação da gorjeta', 'De ' || replace(trim_scale(p.antes)::text, '.', ',') || ' para ' || replace(trim_scale(p.pontos)::text, '.', ',') || case when p.pontos = 1 then ' ponto' else ' pontos' end
      from ponto p where p.pontos <> p.antes
    union all
    select t.id, t.nome, 4, 'Transferência de unidade', 'De ' || t.unidade_antes || ' para ' || t.unidade from troca t where t.unidade <> t.unidade_antes
  )
  select (select coalesce(jsonb_agg(c.coluna order by c.parte, c.id), '[]')
            from (select 1 as parte, m.id, jsonb_build_object('id', m.id, 'ano', m.ano, 'nome', m.nome, 'marca', nullif(concat_ws(' · ',
                           case when exists (select 1 from reg r where r.competencia = m.id and r.folha like '13º%') then '13º' end,
                           case when exists (select 1 from verba v where v.competencia = m.id and v.ferias) then 'férias' end,
                           case when t.salario > t.salario_antes then 'aumento' end,
                           case when not m.tem then 'sem folha' end), ''))
                           || case when s.n is null then '{}' else jsonb_build_object('rescisao', jsonb_build_object('tipo', case s.n when 1 then 'saida' else 'complementar' end, 'valor', s.valor)) end as coluna
                    from mes m left join troca t on t.id = m.id left join saida s on s.competencia = m.id
                  union all
                  select 2, a.ano, jsonb_build_object('id', a.ano, 'ano', a.ano, 'nome', a.ano, 'tipo', 'ano',
                           'marca', case when a.meses = 0 then 'sem folha' when a.meses = 1 then '1 mês' when a.meses < 12 then a.meses || ' meses' end,
                           'contra', case when a.comuns > 0 then (a.ano::integer - 1) || case when a.comuns < 12 then ', nos mesmos meses' else '' end end)
                    from (select m.ano, count(*) filter (where m.tem) as meses, count(*) filter (where m.com_antes) as comuns from mes m group by m.ano) a) c),
         (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome, 'valores', s.valores || vazio.meses, 'variacoes', s.variacoes) || x.mais
                    || case when x.id in ('bruto', 'liquido') then jsonb_build_object('cores', s.cores) else '{}' end
                    || case when x.id = 'liquido' then jsonb_build_object('verbas', (
                         select jsonb_build_array(jsonb_build_object('nome', 'Média mensal', 'valores', jsonb_object_agg(q.ano, q.valor), 'variacoes', coalesce(jsonb_object_agg(q.ano, q.pct) filter (where q.pct is not null), '{}'),
                                  'cores', coalesce(jsonb_object_agg(q.ano, case when q.pct > 0 then 'verde' else 'vermelho' end) filter (where q.pct <> 0), '{}'),
                                  'dicas', jsonb_object_agg(q.ano, coalesce(case when q.pct > 0 then '+' when q.pct < 0 then '−' else '' end || regexp_replace(translate(to_char(abs(q.pct), 'FM999,999,990.0'), ',.', '.,'), ',0$', '') || '% × média de ' || q.contra || E'\n', '')
                                                                     || 'Média de ' || q.meses || case when q.meses = 1 then ' mês' else ' meses' end)))
                           from medias q)) else '{}' end
                    || case when x.id in ('bruto', 'descontos') then jsonb_build_object('verbas', (
                         select coalesce(jsonb_agg(jsonb_build_object('nome', q.verba, 'valores', q.valores, 'variacoes', q.variacoes) order by o.ordem nulls last, q.verba), '[]')
                           from serie q join (select i.linha, i.nome, min(i.ordem) as ordem from item i group by i.linha, i.nome) o on o.linha = q.linha and o.nome = q.verba where q.linha = x.id)) else '{}' end
                    order by x.n), '[]')
            from (values (1, 'bruto', 'Bruto', '{}'::jsonb), (2, 'descontos', 'Descontos', '{}'), (3, 'liquido', 'Líquido', '{"tipo": "total"}'),
                         (4, 'fgts', 'FGTS', '{"tipo": "info", "dica": "Depósito feito pela empresa. Não entra no líquido"}')) x(n, id, nome, mais)
            join serie s on s.linha = x.id and s.verba is null
            cross join (select coalesce(jsonb_object_agg(m.id, null::text) filter (where not m.tem), '{}') as meses from mes m) vazio),
         (select coalesce(jsonb_agg(jsonb_build_object('quando', v.nome, 'tipo', v.tipo, 'texto', v.texto) order by v.id desc, v.ordem), '[]') from mov v)
    into v_colunas, v_linhas, v_mov;

  return jsonb_build_object('ve_valores', true, 'aviso', null, 'matricula', p_matricula, 'colunas', v_colunas, 'linhas', v_linhas, 'grafico', 'liquido', 'movimentacoes', v_mov);
end $$;

-- Nos meses com rescisão, o líquido tem de subir exatamente o que ela pagou. Todo o resto tem de sair igual.
do $depois$
declare v_ruins integer; v_mudou integer;
begin
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from fechamento_folha.folha_evolucao_leitores l join tata_plus.profiles p on p.matricula = l.matricula and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1), ''), true);
  if nullif(current_setting('request.jwt.claims', true), '') is not null then
    with resposta as (select a.matricula, a.g as antes, tata_plus.folha_evolucao(a.matricula) as g from evolucao_antes a),
    pago as (
      select e.matricula, a.competencia, sum(case v.tipo when 'Desconto' then v.valor else - v.valor end) as valor
        from fechamento_folha.folha_extrato_verbas v join fechamento_folha.folha_verbas c on c.codigo = v.codigo and c.tipo = v.tipo and c.folha is null and c.grupo = 'rescisão'
        join fechamento_folha.folha_extrato_pessoas e on e.id = v.pessoa_id join fechamento_folha.folha_extrato_arquivos a on a.id = e.arquivo_id group by 1, 2
    ),
    liquido as (                                      -- mês a mês, o líquido de antes e o de agora
      select r.matricula, k.key as mes, (d.linha -> 'valores' ->> k.key)::numeric as agora, k.value::numeric as antes
        from resposta r cross join lateral jsonb_array_elements(r.g -> 'linhas') d(linha) cross join lateral jsonb_array_elements(r.antes -> 'linhas') o(linha) cross join lateral jsonb_each_text(o.linha -> 'valores') k
       where d.linha ->> 'id' = 'liquido' and o.linha ->> 'id' = 'liquido' and length(k.key) = 7
    ),
    resto as (                                        -- o que não pode mudar em ninguém: bruto, FGTS, movimentações e as colunas, sem o campo novo. Em quem não tem rescisão, nada
      select count(*) filter (where (select jsonb_agg(c.coluna - 'rescisao' order by c.n) from jsonb_array_elements(r.g -> 'colunas') with ordinality c(coluna, n)) is distinct from nullif(r.antes -> 'colunas', '[]')
                                 or r.g -> 'movimentacoes' is distinct from r.antes -> 'movimentacoes'
                                 or (select jsonb_agg(d.linha order by d.linha ->> 'id') from jsonb_array_elements(r.g -> 'linhas') d(linha) where d.linha ->> 'id' in ('bruto', 'fgts')) is distinct from (select jsonb_agg(o.linha order by o.linha ->> 'id') from jsonb_array_elements(r.antes -> 'linhas') o(linha) where o.linha ->> 'id' in ('bruto', 'fgts'))
                                 or (r.g is distinct from r.antes and not exists (select 1 from jsonb_array_elements(r.g -> 'colunas') c(coluna) where c.coluna ? 'rescisao'))) as ruins from resposta r
    )
    select (select ruins from resto) + count(*) filter (where l.agora - l.antes is distinct from coalesce(p.valor, 0) and l.antes is not null), count(*) filter (where l.agora <> l.antes)
      into v_ruins, v_mudou from liquido l left join pago p on p.matricula = l.matricula and p.competencia = l.mes;
    if v_ruins <> 0 then raise exception 'Há % diferenças que não são da rescisão. Nada foi aplicado.', v_ruins; end if;
    if v_mudou is distinct from (select count(distinct (e.matricula, a.competencia)) from fechamento_folha.folha_extrato_verbas v join fechamento_folha.folha_verbas c on c.codigo = v.codigo and c.tipo = v.tipo and c.folha is null and c.grupo = 'rescisão'
                                   join fechamento_folha.folha_extrato_pessoas e on e.id = v.pessoa_id join fechamento_folha.folha_extrato_arquivos a on a.id = e.arquivo_id where v.valor <> 0) then raise exception 'Nem todo mês com rescisão mudou: %. Nada foi aplicado.', v_mudou; end if;
  end if;
  perform set_config('request.jwt.claims', '', true);
  if has_function_privilege('anon', 'tata_plus.folha_evolucao(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_evolucao(text)', 'execute') then raise exception 'Acesso errado na função. Nada foi aplicado.'; end if;
end $depois$;
