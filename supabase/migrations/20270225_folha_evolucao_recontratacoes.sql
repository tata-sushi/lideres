-- Folha de Pagamento, Evolução: quem saiu e voltou aparece uma vez só, com todos os períodos na mesma linha do tempo.
-- Cada volta à empresa tem uma matrícula nova. A ligação entre as matrículas fica em uma tabela à parte: as folhas gravadas não mudam, e cada valor continua na matrícula de origem.
-- Quem virou PJ sem sair da empresa (contrato PJ em Direitos e folha encerrada) deixa de aparecer como desligamento: a movimentação é Mudança para PJ, e rescisao.tipo é pj.
-- Demitido na folha de quem continuou trabalhando é transferência de CNPJ: também não é desligamento.
-- Fora isso, sem ligação gravada a resposta é a de antes, para todos. As ligações entram direto no banco, nunca em arquivo.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que a aba recebe hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_evolucao(text)')) is distinct from 'b2a775cfbabdb97ab5910cdc9765a433' then raise exception 'folha_evolucao mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from fechamento_folha.folha_evolucao_leitores l join tata_plus.profiles p on p.matricula = l.matricula and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1), ''), true);
  create temp table evolucao_de_hoje on commit drop as
    select x.matricula, tata_plus.folha_evolucao(x.matricula) as g from (select distinct e.matricula from fechamento_folha.folha_extrato_pessoas e union all select null) x where nullif(current_setting('request.jwt.claims', true), '') is not null;
  perform set_config('request.jwt.claims', '', true);
end $antes$;

-- O que a Evolução precisa saber de uma matrícula e que não está nem na folha nem no cadastro: qual era a anterior da mesma pessoa e quando ela saiu.
-- Cada matrícula tem no máximo uma anterior e uma seguinte: quem voltou duas vezes tem duas ligações.
create table fechamento_folha.folha_evolucao_matriculas (
  matricula text primary key,
  anterior text unique,                    -- a matrícula anterior da mesma pessoa
  troca boolean not null default false,    -- só trocou o número, na folha ou no cadastro: não houve saída entre as duas
  saida text,                              -- quando esta matrícula saiu: AAAA-MM-DD ou, se só se sabe o mês, AAAA-MM. Para quem não está no cadastro
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_evolucao_matriculas_textos check (matricula <> '' and matricula = btrim(matricula) and anterior <> '' and anterior = btrim(anterior) and matricula <> anterior),
  constraint folha_evolucao_matriculas_saida check (saida ~ '^\d{4}-(0[1-9]|1[0-2])(-(0[1-9]|[12]\d|3[01]))?$'),
  constraint folha_evolucao_matriculas_util check (anterior is not null or (saida is not null and not troca))
);
alter table fechamento_folha.folha_evolucao_matriculas enable row level security;
revoke all on fechamento_folha.folha_evolucao_matriculas from public, anon, authenticated;
create trigger carimbar_atualizacao before insert or update on fechamento_folha.folha_evolucao_matriculas for each row execute function registro.carimbar_atualizacao();
create trigger registrar_movimentacao after insert or update or delete on fechamento_folha.folha_evolucao_matriculas for each row execute function registro.registrar_movimentacao('matricula', 'anterior');
create trigger registrar_truncate after truncate on fechamento_folha.folha_evolucao_matriculas for each statement execute function registro.registrar_truncate();

-- Quantos meses há de um mês (AAAA-MM) a outro.
create function fechamento_folha.meses_entre(p_de text, p_ate text)
returns integer
language sql
immutable
set search_path to 'pg_catalog'
as $$
  select (left(p_ate, 4)::integer * 12 + right(p_ate, 2)::integer) - (left(p_de, 4)::integer * 12 + right(p_de, 2)::integer);
$$;

-- Uma data ou um mês do jeito que se lê: 2024-10-26 vira 26/10/2024, e 2024-10 vira 10/2024.
create function fechamento_folha.dia_ou_mes(p_data text)
returns text
language sql
immutable
set search_path to 'pg_catalog'
as $$
  select case when length(p_data) = 10 then right(p_data, 2) || '/' || substr(p_data, 6, 2) else right(p_data, 2) end || '/' || left(p_data, 4);
$$;

-- Os períodos da pessoa, um por matrícula com folha, da mais antiga para a mais nova. Da segunda em diante, diz se é Recontratação ou Efetivação e quantos meses inteiros ela ficou fora.
-- Sem saída nem intervalo entre as duas, a folha só trocou o número: tipo fica vazio, e vez, que numera os períodos de verdade, não muda.
-- fim diz o que o fim do período significa: saida, efetivacao (o estágio ou o aprendizado que virou CLT), pj (a folha acabou porque a pessoa virou PJ) ou troca (só mudou o número).
create function fechamento_folha.evolucao_periodos(p_matriculas text[])
returns table (n integer, matricula text, admissao date, saiu_em text, saiu text, de text, ate text, vinculo text, cargo_de text, cargo_ate text, n_antes integer, saiu_antes text, fim_antes text, cargo_antes text, inicio text, fora integer, escondidos integer, tipo text, vez integer, ativo_ate text, fim text)
language sql
stable
rows 3
set search_path to 'fechamento_folha', 'tata_plus'
as $$
  with folha as (
    select array_position(p_matriculas, x.matricula) as n, x.matricula, a.competencia, a.folha, x.id, x.admissao, x.vinculo, nullif(btrim(x.cargo), '') as cargo, x.situacao, x.liquido
      from folha_extrato_pessoas x join folha_extrato_arquivos a on a.id = x.arquivo_id where x.matricula = any(p_matriculas)
  ),
  ativa as (                                          -- o último mês trabalhado, com líquido. Demitido antes dele é transferência de CNPJ, não saída
    select f.n, max(f.competencia) as ultimo from folha f where f.folha = 'Mensal' and f.situacao is distinct from 'Demitido' and f.liquido <> 0 group by f.n
  ),
  uma as (                                            -- o mês da saída vem da folha; sem ela, do cadastro. Mês só com adiantamento não conta
    select f.n, f.matricula, max(f.admissao) as admissao, coalesce(to_char(max(p.data_demissao), 'YYYY-MM-DD'), max(k.saida)) as saiu_em, min(f.competencia) as de, max(f.competencia) as ate, (array_agg(f.vinculo order by f.competencia desc, f.id desc))[1] as vinculo,
           coalesce(left(max(k.saida), 7), min(f.competencia) filter (where f.folha = 'Mensal' and f.situacao = 'Demitido' and f.competencia >= coalesce(a.ultimo, '')), to_char(max(p.data_demissao), 'YYYY-MM')) as saiu, coalesce(bool_or(k.troca), false) as troca, max(a.ultimo) as ativo_ate
      from folha f left join profiles p on p.matricula = f.matricula left join folha_evolucao_matriculas k on k.matricula = f.matricula left join ativa a on a.n = f.n where exists (select 1 from folha u where u.competencia = f.competencia and u.folha <> 'Adiantamento') group by f.n, f.matricula
  ),
  com_cargo as (                                      -- o cargo da entrada e o do mês da saída: o que vem depois dela é complementar
    select u.*, (select f.cargo from folha f where f.n = u.n and f.cargo is not null order by f.competencia, (f.folha = 'Mensal') desc, f.id limit 1) as cargo_de,
           (select f.cargo from folha f where f.n = u.n and f.cargo is not null and f.competencia <= coalesce(u.saiu, u.ate) order by f.competencia desc, (f.folha = 'Mensal') desc, f.id desc limit 1) as cargo_ate from uma u
  ),
  par as (
    select u.*, lag(u.n) over w as n_antes, lag(u.saiu) over w as saiu_antes, greatest(lag(u.ate) over w, lag(u.saiu) over w) as fim_antes, lag(u.cargo_ate) over w as cargo_antes, lag(u.vinculo) over w as vinculo_antes,
           greatest(least(u.de, to_char(u.admissao, 'YYYY-MM')), least(u.de, coalesce(lag(u.saiu) over w, lag(u.ate) over w))) as inicio      -- na admissão, mesmo que falte a folha desse mês, e nunca antes da saída anterior
      from com_cargo u window w as (order by u.n)
  ),
  dif as (
    select p.*, meses_entre(coalesce(p.saiu_antes, p.fim_antes), p.inicio) - 1 as fora, meses_entre(p.fim_antes, p.inicio) - 1 as escondidos from par p
  ),
  nomeado as (
    select d.*, case when d.n_antes is null or d.troca then null when d.vinculo_antes in ('Estagiário', 'Aprendiz') and d.vinculo not in ('Estagiário', 'Aprendiz') and d.fora < 1 then 'Efetivação' when d.saiu_antes is not null or d.fora > 0 then 'Recontratação' end as tipo from dif d
  )
  select z.n, z.matricula, z.admissao, z.saiu_em, z.saiu, z.de, z.ate, z.vinculo, z.cargo_de, z.cargo_ate, z.n_antes, z.saiu_antes, z.fim_antes, z.cargo_antes, z.inicio, z.fora, z.escondidos, z.tipo, (count(z.tipo) over (order by z.n))::integer, z.ativo_ate,
         case when lead(z.troca) over (order by z.n) then 'troca' when lead(z.tipo) over (order by z.n) = 'Efetivação' then 'efetivacao'
              when lead(z.n) over (order by z.n) is null and (z.saiu is not null or z.ate < (select max(a.competencia) from folha_extrato_arquivos a where a.folha = 'Mensal'))
                   and (select d.detalhes ->> 'vinculo' from dp_rh.colaborador_direitos d where d.matricula = any(p_matriculas) and d.direito = 'contrato' order by d.inicio desc limit 1) = 'PJ' then 'pj'   -- a folha acabou, e em Direitos a pessoa é PJ: não saiu da empresa
              else 'saida' end
    from nomeado z;
$$;
revoke all on function fechamento_folha.meses_entre(text, text), fechamento_folha.dia_ou_mes(text), fechamento_folha.evolucao_periodos(text[]) from public, anon, authenticated;

-- A de antes, com as matrículas da mesma pessoa juntas: nas listas, uma linha por pessoa e os periodos; no detalhe, uma coluna para o tempo fora e, nas movimentações, cada saída e cada volta.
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
  v_mats    text[];                                   -- as matrículas da pessoa, da mais antiga para a mais nova
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  -- só quem está na liberação da Evolução: ser administrador ou poder ver os valores da folha não basta
  if not exists (select 1 from fechamento_folha.folha_evolucao_leitores l where l.matricula = tata_plus.minha_matricula()) then
    return case when p_matricula is null then '{"ve_valores": false, "pessoas": []}'::jsonb else '{"ve_valores": false, "colunas": [], "linhas": [], "movimentacoes": []}'::jsonb end;
  end if;

  if p_matricula is null then                         -- quem está ativo hoje e tem pelo menos uma folha importada
    return (
    with recursive ligada as (                        -- cada matrícula antiga e as que vieram depois dela
      select l.anterior as matricula, l.matricula as atual, 1 as n from fechamento_folha.folha_evolucao_matriculas l where l.anterior is not null
      union all
      select d.matricula, l.matricula, d.n + 1 from ligada d join fechamento_folha.folha_evolucao_matriculas l on l.anterior = d.atual where d.n < 20
    ),
    nova as (select distinct on (d.matricula) d.matricula, d.atual, d.n from ligada d order by d.matricula, d.n desc),
    com_folha as (select x.matricula, coalesce(z.atual, x.matricula) as atual from (select distinct e.matricula from fechamento_folha.folha_extrato_pessoas e) x left join nova z on z.matricula = x.matricula),
    historico as (                                    -- os períodos de quem saiu e voltou. A saída vem do cadastro ou do que foi conferido à parte; sem elas, só o mês (AAAA-MM), da folha
      select z.atual, h.periodos, h.admissao from (select nova.atual, array_agg(nova.matricula order by nova.n desc) || nova.atual as todas from nova group by nova.atual) z
       cross join lateral (select jsonb_agg(jsonb_build_object('matricula', w.matricula, 'admissao', w.admissao, 'saida', w.saida) order by w.vez) as periodos, (array_agg(w.admissao order by w.vez desc))[1] as admissao
                             from (select e.vez, (array_agg(e.matricula order by e.n desc))[1] as matricula, (array_agg(e.admissao order by e.n))[1] as admissao, (array_agg(case when e.fim <> 'pj' then coalesce(e.saiu_em, e.saiu) end order by e.n desc))[1] as saida
                                     from fechamento_folha.evolucao_periodos(z.todas) e group by e.vez) w having count(*) > 1) h
    )
    select jsonb_build_object('ve_valores', true, 'aviso', null, 'pessoas', (
      select coalesce(jsonb_agg(jsonb_build_object('matricula', p.matricula, 'nome', btrim(p.nome), 'unidade', coalesce(fechamento_folha.unidade_padrao(p.unidade), 'Sem unidade'),
                                                   'departamento', coalesce(nullif(btrim(p.departamento), ''), 'Sem departamento'), 'cargo', p.cargo, 'admissao', coalesce(h.admissao, p.data_admissao))
                                || case when h.atual is null then '{}' else jsonb_build_object('periodos', h.periodos) end order by p.nome, p.matricula), '[]')
        from tata_plus.profiles p left join historico h on h.atual = p.matricula
       where p.status = 'Ativo' and p.matricula in (select c.atual from com_folha c)),
      -- quem tem folha e não está ativo: com os dados do cadastro ou, se não estiver nele, os da última folha, como estão lá. Quem saiu e voltou aparece uma vez, pela matrícula mais nova; as outras matrículas são uma linha cada
      'desligados', (
      select coalesce(jsonb_agg(jsonb_build_object('matricula', g.matricula, 'nome', g.nome, 'unidade', g.unidade, 'departamento', g.departamento, 'cargo', g.cargo, 'admissao', coalesce(h.admissao, g.admissao),
                                                   'desligamento', g.desligamento, 'ultima_folha', g.ultima_folha, 'nome_repetido', g.repetido)
                                || case when h.atual is null then '{}' else jsonb_build_object('periodos', h.periodos) end order by g.chave, g.matricula), '[]')
        from (select q.*, count(*) over (partition by q.chave) > 1 as repetido        -- o mesmo nome em outra matrícula com folha, ativa ou não: quem saiu e voltou
                from (select u.atual as matricula, coalesce(p.status = 'Ativo', false) as ativo, case when p.matricula is null then btrim(u.nome) else btrim(p.nome) end as nome, fechamento_folha.chave_cargo(case when p.matricula is null then u.nome else p.nome end) as chave,
                             case when p.matricula is null then u.unidade else coalesce(fechamento_folha.unidade_padrao(p.unidade), 'Sem unidade') end as unidade,
                             coalesce(nullif(btrim(case when p.matricula is null then u.departamento else p.departamento end), ''), 'Sem departamento') as departamento,
                             case when p.matricula is null then u.cargo else p.cargo end as cargo, case when p.matricula is null then u.admissao else p.data_admissao end as admissao,
                             coalesce(p.data_demissao, case when length(k.saida) = 10 then k.saida::date end) as desligamento, u.competencia as ultima_folha
                        from (select distinct on (c.atual) c.atual, x.*, a.competencia        -- adiantamento só vale se for a única folha da pessoa
                                from com_folha c join fechamento_folha.folha_extrato_pessoas x on x.matricula = c.matricula join fechamento_folha.folha_extrato_arquivos a on a.id = x.arquivo_id
                               order by c.atual, a.folha = 'Adiantamento', a.competencia desc, x.matricula = c.atual desc, (a.folha = 'Mensal') desc, x.id desc) u
                        left join tata_plus.profiles p on p.matricula = u.atual left join fechamento_folha.folha_evolucao_matriculas k on k.matricula = u.atual) q) g left join historico h on h.atual = g.matricula
       where not g.ativo)));
  end if;

  with recursive antes as (
    select p_matricula as m, 0 as n union all select l.anterior, a.n - 1 from antes a join fechamento_folha.folha_evolucao_matriculas l on l.matricula = a.m and l.anterior is not null where a.n > -20
  ), depois as (
    select p_matricula as m, 0 as n union all select l.matricula, d.n + 1 from depois d join fechamento_folha.folha_evolucao_matriculas l on l.anterior = d.m where d.n < 20
  )
  select array_agg(z.m order by z.n) into v_mats from (select * from antes union select * from depois) z;

  with recursive tudo as (                            -- as linhas da pessoa em cada folha: pode haver mais de uma no mês (adiantamento, 13º, duas filiais, a saída e a volta)
    select a.competencia, a.folha, x.id, x.filial, x.unidade, nullif(btrim(x.cargo), '') as cargo, nullif(x.salario, 0) as salario, coalesce(x.fgts, 0) as fgts, x.situacao, x.liquido as impresso,
           array_position(v_mats, x.matricula) as periodo
      from fechamento_folha.folha_extrato_pessoas x
      join fechamento_folha.folha_extrato_arquivos a on a.id = x.arquivo_id
     where x.matricula = any(v_mats)
  ),
  reg as (                                            -- adiantamento sozinho ainda não é a folha do mês: ele só entra na conta junto com ela
    select t.* from tudo t where exists (select 1 from tudo u where u.competencia = t.competencia and u.folha <> 'Adiantamento')
  ),
  periodo as (select e.* from fechamento_folha.evolucao_periodos(v_mats) e),
  volta as (                                          -- quem saiu e voltou, ou foi efetivado: o primeiro mês de cada período novo
    select p.*, count(*) filter (where p.escondidos > 0) over (order by p.n) as ordem from periodo p where p.tipo is not null
  ),
  mes as (                                            -- do primeiro ao último mês com folha, sem pular nenhum, a não ser os que a pessoa passou fora da empresa
    select d.*, d.tem and exists (select 1 from reg where reg.competencia = d.ano_antes) as com_antes, d.tem and exists (select 1 from reg where reg.competencia = d.ano_depois) as com_depois
      from (select to_char(g, 'YYYY-MM') as id, to_char(g, 'YYYY') as ano, (array['Jan', 'Fev', 'Mar', 'Abr', 'Mai', 'Jun', 'Jul', 'Ago', 'Set', 'Out', 'Nov', 'Dez'])[extract(month from g)::integer] || to_char(g, '/YY') as nome,
                   to_char(g - interval '1 month', 'YYYY-MM') as antes, to_char(g - interval '1 year', 'YYYY-MM') as ano_antes, to_char(g + interval '1 year', 'YYYY-MM') as ano_depois,
                   exists (select 1 from reg where reg.competencia = to_char(g, 'YYYY-MM')) as tem
              from generate_series((select min(reg.competencia || '-01')::timestamp from reg), (select max(reg.competencia || '-01')::timestamp from reg), interval '1 month') g) d
     where not exists (select 1 from volta b where d.id > b.fim_antes and d.id < b.inicio)
  ),
  verba as (                                          -- cada verba com o grupo, o nome e a ordem do cadastro. Sem cadastro, vale o grupo do tipo e o nome da folha
    select r.competencia, r.periodo, coalesce(c.nome, btrim(v.verba)) as nome, c.ordem, coalesce(c.ferias, false) as ferias, v.tipo, v.valor,
           coalesce(c.grupo, case v.tipo when 'Provento' then 'bruto' when 'Desconto' then 'descontos' else 'fora' end) as grupo
      from reg r
      join fechamento_folha.folha_extrato_verbas v on v.pessoa_id = r.id
      left join lateral (select k.* from fechamento_folha.folha_verbas k
                          where k.codigo = v.codigo and k.tipo = v.tipo and (k.folha is null or k.folha = r.folha) order by k.folha nulls last limit 1) c on true
  ),
  saida as (                                          -- os meses de rescisão, pela própria folha: a pessoa está como Demitido ou há a verba que paga a rescisão. A conta recomeça em cada período: o primeiro é o da saída; os outros, complementares
    select y.competencia, min(y.n) as n, sum(y.valor) as valor, max((select p.fim from periodo p where p.n = y.periodo)) as fim
      from (select z.*, dense_rank() over (partition by z.periodo order by z.competencia) as n
              from (select r.competencia, r.periodo, r.impresso as valor from reg r where r.folha = 'Mensal' and r.situacao = 'Demitido'
                    union all
                    select v.competencia, v.periodo, case v.tipo when 'Desconto' then v.valor else - v.valor end from verba v where v.grupo = 'rescisão') z
              join periodo p on p.n = z.periodo and p.fim <> 'troca' and z.competencia >= greatest(coalesce(p.ativo_ate, ''), coalesce(p.saiu, ''))) y group by y.competencia   -- na transferência de CNPJ e na troca de número não há desligamento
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
      left join parcela a on a.linha = p.linha and a.verba is not distinct from p.verba and a.competencia = m.antes and not exists (select 1 from volta b where b.inicio = m.id)   -- a volta não se compara com o período anterior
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
    select p.n, p.id, p.nome, e.filial, e.cargo, e.salario, e.unidade, e.periodo
      from passo p cross join lateral (select r.* from reg r where r.competencia = p.id order by (r.folha = 'Mensal') desc, r.periodo desc, r.folha = 'Adiantamento', r.id desc limit 1) e where p.n = 1
    union all
    select p.n, p.id, p.nome, coalesce(e.filial, a.filial), coalesce(e.cargo, a.cargo), coalesce(e.salario, a.salario),
           case when coalesce(e.filial, a.filial) = a.filial or (e.filial = 1 and a.filial in (3, 5) and a.id < '2025-05' and p.id >= '2025-05') then a.unidade   -- em maio/2025 a folha juntou as filiais 3 e 5 na 1: ninguém mudou de unidade
                else e.unidade end, coalesce(e.periodo, a.periodo)
      from estado a join passo p on p.n = a.n + 1          -- depois da volta, o que a matrícula antiga ainda recebe não muda o cargo nem o salário
      left join lateral (select r.* from reg r where r.competencia = p.id and r.periodo >= a.periodo order by (r.folha = 'Mensal') desc, r.periodo desc, r.folha = 'Adiantamento', (r.filial <> a.filial) desc, r.id desc limit 1) e on true
  ),
  troca as (                                          -- cada período começa do zero: nada se compara com o anterior
    select e.*, lag(e.cargo) over w as cargo_antes, lag(e.salario) over w as salario_antes, lag(e.unidade) over w as unidade_antes from (select s.*, p.vez from estado s join periodo p on p.n = s.periodo) e window w as (partition by e.vez order by e.n)
  ),
  ponto as (                                          -- a pontuação da gorjeta de cada mês, da foto do fechamento. Com duas unidades no mês, a de destino
    select y.*, lag(y.pontos) over (partition by y.vez order by y.id) as antes
      from (select distinct on (m.id) m.id, m.nome, r.ponto_gorjeta as pontos, p.vez
              from mes m join fechamento_folha.resultado_mes r on r.competencia = m.id and r.matricula = any(v_mats) and r.ponto_gorjeta > 0
              left join troca t on t.id = m.id left join periodo p on p.n = array_position(v_mats, r.matricula)
             order by m.id, array_position(v_mats, r.matricula) desc, (r.unidade = t.unidade) desc nulls last, r.gorjeta desc, r.ponto_gorjeta desc) y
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
    union all                                         -- quem tem mais de um período: cada volta e cada saída, da mais nova para a mais antiga. O fim do estágio ou do aprendizado de quem foi efetivado não é saída, e quem virou PJ também não saiu
    select m.id, m.nome, 1 - 2 * b.n, b.tipo, case when b.tipo = 'Efetivação' then coalesce('De ' || b.cargo_antes || ' para ' || b.cargo_de || ', em ', 'Em ') || k.dia
                                                   else 'Em ' || k.dia || coalesce(', como ' || b.cargo_de, '') || ', após ' || case when b.fora > 1 then b.fora || ' meses' when b.fora = 1 then '1 mês' else 'menos de 1 mês' end end
      from volta b join mes m on m.id = b.inicio cross join lateral (select fechamento_folha.dia_ou_mes(case when to_char(b.admissao, 'YYYY-MM') = b.inicio then to_char(b.admissao, 'YYYY-MM-DD') else b.inicio end) as dia) k
    union all
    select m.id, m.nome, - 2 * p.n, case p.fim when 'pj' then 'Mudança para PJ' else 'Saída' end, 'Em ' || fechamento_folha.dia_ou_mes(case when left(p.saiu_em, 7) = m.id then p.saiu_em else m.id end) || coalesce(', como ' || p.cargo_ate, '')
      from periodo p join mes m on m.id = case p.fim when 'pj' then coalesce(p.saiu, p.ate) else p.saiu end where p.fim = 'pj' or (p.fim = 'saida' and exists (select 1 from volta))
  )
  select (select coalesce(jsonb_agg(c.coluna order by c.parte, c.id), '[]')
            from (select 1 as parte, m.id, jsonb_build_object('id', m.id, 'ano', m.ano, 'nome', m.nome, 'marca', nullif(concat_ws(' · ',
                           case when exists (select 1 from reg r where r.competencia = m.id and r.folha like '13º%') then '13º' end,
                           case when exists (select 1 from verba v where v.competencia = m.id and v.ferias) then 'férias' end,
                           case when t.salario > t.salario_antes then 'aumento' end,
                           case when not m.tem then 'sem folha' end), ''))
                           || case when s.n is null then '{}' else jsonb_build_object('rescisao', jsonb_build_object('tipo', case when s.n > 1 then 'complementar' else s.fim end, 'valor', s.valor)) end as coluna
                    from mes m left join troca t on t.id = m.id left join saida s on s.competencia = m.id
                  union all
                  select 2, a.ano, jsonb_build_object('id', a.ano, 'ano', a.ano, 'nome', a.ano, 'tipo', 'ano',
                           'marca', case when a.meses = 0 then 'sem folha' when a.meses = 1 then '1 mês' when a.meses < 12 then a.meses || ' meses' end,
                           'contra', case when a.comuns > 0 then (a.ano::integer - 1) || case when a.comuns < 12 then ', nos mesmos meses' else '' end end)
                    from (select m.ano, count(*) filter (where m.tem) as meses, count(*) filter (where m.com_antes) as comuns from mes m group by m.ano) a
                  union all                           -- o tempo fora da empresa é uma coluna só, sem valor nenhum, nos meses e nos anos: não conta como zero nem entra na média
                  select 1, b.fim_antes || '-fora', jsonb_build_object('id', 'fora-' || b.ordem, 'tipo', 'fora', 'nome', 'Fora', 'marca', k.meses, 'dica', 'Fora da empresa ' || case when b.fora > 1 then 'de ' || to_char(k.de, 'MM/YYYY') || ' a ' || to_char(k.ate, 'MM/YYYY') else 'em ' || to_char(k.de, 'MM/YYYY') end || ' (' || k.meses || ')')
                    from volta b cross join lateral (select (coalesce(b.saiu_antes, b.fim_antes) || '-01')::date + interval '1 month' as de, (b.inicio || '-01')::date - interval '1 month' as ate, b.fora || case when b.fora = 1 then ' mês' else ' meses' end as meses) k where b.escondidos > 0
                  union all
                  select 2, min(y.ano), jsonb_build_object('id', 'fora-a' || min(y.ano), 'tipo', 'fora', 'nome', 'Fora', 'marca', min(y.ano) || case when count(*) > 1 then ' a ' || max(y.ano) else '' end,
                                                           'dica', 'Sem folha ' || case when count(*) > 1 then 'de ' || min(y.ano) || ' a ' || max(y.ano) else 'em ' || min(y.ano) end || ': fora da empresa')
                    from (select g::text as ano, g - row_number() over (order by g) as grupo from generate_series((select min(m.ano) from mes m)::integer, (select max(m.ano) from mes m)::integer) g where not exists (select 1 from mes m where m.ano = g::text)) y group by y.grupo) c),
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

-- Ainda sem ligação nenhuma, tudo tem de sair igual: as listas e cada pessoa. Só muda quem virou PJ (a marca da rescisão e a movimentação nova) e quem a folha mostra como Demitido em uma transferência de CNPJ (a marca sai).
do $depois$
declare v_ruins integer; v_pj integer; v_esperado integer;
begin
  perform set_config('request.jwt.claims', coalesce((select json_build_object('role', 'authenticated', 'email', p.email)::text from fechamento_folha.folha_evolucao_leitores l join tata_plus.profiles p on p.matricula = l.matricula and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1), ''), true);
  with resposta as (select a.matricula, a.g as antes, tata_plus.folha_evolucao(a.matricula) as g from evolucao_de_hoje a),
  lados as (                                          -- cada resposta sem o que pode mudar, e as marcas de rescisão à parte
    select r.matricula, l.lado, l.x - 'colunas' - 'movimentacoes' as resto, (select jsonb_agg(c.coluna - 'rescisao' order by c.n) from jsonb_array_elements(l.x -> 'colunas') with ordinality c(coluna, n)) as colunas,
           (select jsonb_agg(m.mov order by m.n) filter (where m.mov ->> 'tipo' <> 'Mudança para PJ') from jsonb_array_elements(l.x -> 'movimentacoes') with ordinality m(mov, n)) as movimentacoes, (select count(*) from jsonb_array_elements(l.x -> 'movimentacoes') m(mov) where m.mov ->> 'tipo' = 'Mudança para PJ') as pj,
           (select jsonb_agg(c.coluna -> 'rescisao' order by c.n) from jsonb_array_elements(l.x -> 'colunas') with ordinality c(coluna, n)) as marcas
      from resposta r cross join lateral (values ('antes', r.antes), ('agora', r.g)) l(lado, x)
  ),
  transferidas as (                                   -- Demitido na folha, mas continuou: é transferência de CNPJ, e a marca de saída sai
    select e.matricula from fechamento_folha.folha_extrato_pessoas e join fechamento_folha.folha_extrato_arquivos a on a.id = e.arquivo_id where a.folha = 'Mensal'
     group by 1 having min(a.competencia) filter (where e.situacao = 'Demitido') < max(a.competencia) filter (where e.situacao is distinct from 'Demitido' and e.liquido <> 0)
  )
  select count(*) filter (where n.resto is distinct from o.resto or n.colunas is distinct from o.colunas or n.movimentacoes is distinct from o.movimentacoes or (n.marcas is distinct from o.marcas and n.pj = 0 and n.matricula not in (select t.matricula from transferidas t))), count(*) filter (where n.pj > 0)
    into v_ruins, v_pj from lados n join lados o on o.matricula is not distinct from n.matricula and o.lado = 'antes' where n.lado = 'agora';
  select count(*) into v_esperado from (select e.matricula, max(a.competencia) as ultima, bool_or(e.situacao = 'Demitido') as saiu from fechamento_folha.folha_extrato_pessoas e join fechamento_folha.folha_extrato_arquivos a on a.id = e.arquivo_id where a.folha <> 'Adiantamento' group by 1) f
   where nullif(current_setting('request.jwt.claims', true), '') is not null and (f.saiu or f.ultima < (select max(a.competencia) from fechamento_folha.folha_extrato_arquivos a where a.folha = 'Mensal'))
     and (select d.detalhes ->> 'vinculo' from dp_rh.colaborador_direitos d where d.matricula = f.matricula and d.direito = 'contrato' order by d.inicio desc limit 1) = 'PJ';
  if v_ruins <> 0 then raise exception 'Mudaram % respostas além do esperado. Nada foi aplicado.', v_ruins; end if;
  if v_pj is distinct from v_esperado then raise exception 'Mudança para PJ em % pessoas, esperava %. Nada foi aplicado.', v_pj, v_esperado; end if;
  perform set_config('request.jwt.claims', '', true);
  if has_function_privilege('anon', 'tata_plus.folha_evolucao(text)', 'execute') or not has_function_privilege('authenticated', 'tata_plus.folha_evolucao(text)', 'execute') or has_function_privilege('authenticated', 'fechamento_folha.evolucao_periodos(text[])', 'execute')
     or has_table_privilege('authenticated', 'fechamento_folha.folha_evolucao_matriculas', 'select') or has_table_privilege('anon', 'fechamento_folha.folha_evolucao_matriculas', 'select') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
