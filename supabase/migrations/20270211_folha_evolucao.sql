-- Folha de Pagamento, aba Evolução: a folha de cada colaborador, mês a mês, tirada dos Extratos Mensais.
-- Só estrutura. Os extratos, o cadastro de verbas e quem pode ler entram direto no banco, nunca em arquivo: o repositório é público.
-- O histórico é uma foto da folha: aqui não há regra de cálculo, só a organização do que a folha trouxe.

-- ───────────── 1) Os extratos ─────────────
-- Uma linha por folha importada.
create table fechamento_folha.folha_extrato_arquivos (
  id bigint generated always as identity primary key,
  competencia text not null,
  folha text not null,
  arquivo text not null,
  emissao date,
  total_proventos numeric(14,2),
  total_descontos numeric(14,2),
  total_liquido numeric(14,2),
  pessoas integer,
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_extrato_arquivos_unica unique (competencia, folha),
  constraint folha_extrato_arquivos_formato check (competencia ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  constraint folha_extrato_arquivos_folha check (folha in ('Mensal', 'Adiantamento', '13º 1ª parcela', '13º 2ª parcela'))
);

-- Uma linha por pessoa em cada folha. Sem chave única de propósito: quem muda de filial no mês tem duas linhas, e a mesma matrícula pode vir duas vezes na mesma filial. A leitura soma todas.
create table fechamento_folha.folha_extrato_pessoas (
  id bigint generated always as identity primary key,
  arquivo_id bigint not null references fechamento_folha.folha_extrato_arquivos (id),
  matricula text not null,
  filial integer not null,                 -- o número da filial na folha
  unidade text not null generated always as (case filial when 1 then 'Itaim' when 3 then 'Administrativo' when 4 then 'Mooca' when 5 then 'Tatá House Itaim' when 6 then 'Lapa' when 7 then 'Pinheiros' when 8 then 'Poke - Pinheiros'
                                                         else 'Filial ' || filial::text end) stored,   -- sai do número da filial, sozinha: quem carrega não preenche
  nome text not null,
  departamento text,
  cargo text,
  vinculo text,
  admissao date,
  situacao text,
  horas_mes numeric,
  salario numeric(14,2),
  proventos numeric(14,2) not null,
  descontos numeric(14,2) not null,
  liquido numeric(14,2) not null,
  informativa numeric(14,2),
  base_inss numeric(14,2),
  base_fgts numeric(14,2),
  fgts numeric(14,2),
  base_irrf numeric(14,2),
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_extrato_pessoas_matricula check (matricula <> '' and matricula = btrim(matricula))
);
create index folha_extrato_pessoas_por_matricula on fechamento_folha.folha_extrato_pessoas (matricula);

-- As verbas de cada linha de pessoa. A mesma verba pode se repetir. O valor é sempre positivo: o sinal vem do tipo.
create table fechamento_folha.folha_extrato_verbas (
  id bigint generated always as identity primary key,
  pessoa_id bigint not null references fechamento_folha.folha_extrato_pessoas (id),
  ordem integer not null,
  codigo integer not null,
  verba text not null,
  tipo text not null,
  referencia text,
  valor numeric(14,2) not null,
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_extrato_verbas_nome check (btrim(verba) <> ''),
  constraint folha_extrato_verbas_tipo check (tipo in ('Provento', 'Desconto', 'Informativa')),
  constraint folha_extrato_verbas_valor check (valor >= 0)
);
create index folha_extrato_verbas_por_pessoa on fechamento_folha.folha_extrato_verbas (pessoa_id);

-- ───────────── 2) O cadastro de verbas e quem pode ler ─────────────
-- O que cada verba faz na conta e como aparece na tela. Mudar aqui muda a aba, sem mexer na função. Códigos com o mesmo nome viram uma linha só.
-- Em qualquer grupo o sinal vem do tipo: provento soma, desconto diminui.
--   bruto e descontos: a linha da tela em que a verba entra.
--   já pago: não entra na conta. É o dinheiro que a pessoa recebeu por outro caminho (os adiantamentos), e por isso o desconto dele soma no líquido.
--   abate 13º: entra no bruto. É o desconto da 1ª parcela, para o 13º não contar duas vezes; o líquido não muda.
--   fora: não entra na conta.
create table fechamento_folha.folha_verbas (
  id bigint generated always as identity primary key,
  codigo integer not null,
  tipo text not null,
  folha text,                              -- nula: vale em qualquer folha. A linha de uma folha específica ganha da geral
  nome text not null,
  grupo text not null,
  ordem integer not null,
  ferias boolean not null default false,   -- o mês com esta verba ganha a marca "férias"
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_verbas_unica unique nulls not distinct (codigo, tipo, folha),
  constraint folha_verbas_nome check (nome <> '' and nome = btrim(nome)),
  constraint folha_verbas_tipo check (tipo in ('Provento', 'Desconto', 'Informativa')),
  constraint folha_verbas_folha check (folha in ('Mensal', 'Adiantamento', '13º 1ª parcela', '13º 2ª parcela')),
  constraint folha_verbas_grupo check (grupo = 'fora' or (grupo in ('bruto', 'descontos', 'já pago', 'abate 13º') and tipo <> 'Informativa'))
);

-- Quem pode ler a aba Evolução, por matrícula. Não há atalho: administrador só lê se estiver aqui. Não usa dp_rh.perm_ver_valores, que os administradores mudam pelo app.
create table fechamento_folha.folha_evolucao_leitores (
  matricula text primary key,
  atualizado_em timestamptz,
  atualizado_por text,
  constraint folha_evolucao_leitores_matricula check (matricula <> '' and matricula = btrim(matricula))
);

-- ───────────── 3) Acesso e registro ─────────────
-- Ninguém lê as tabelas pela página, nem administrador. O registro geral guarda cada carga (qual folha, quando e quantas pessoas) e as mudanças do cadastro e das liberações, mas nenhuma cópia das linhas dos extratos.
do $$
declare t text;
begin
  foreach t in array array['folha_extrato_arquivos', 'folha_extrato_pessoas', 'folha_extrato_verbas', 'folha_verbas', 'folha_evolucao_leitores'] loop
    execute format('alter table fechamento_folha.%I enable row level security', t);
    execute format('revoke all on fechamento_folha.%I from public, anon, authenticated', t);
    execute format('create trigger carimbar_atualizacao before insert or update on fechamento_folha.%I for each row execute function registro.carimbar_atualizacao()', t);
    execute format('create trigger registrar_truncate after truncate on fechamento_folha.%I for each statement execute function registro.registrar_truncate()', t);
  end loop;
end $$;
create trigger registrar_movimentacao after insert or delete or update on fechamento_folha.folha_extrato_arquivos for each row execute function registro.registrar_movimentacao('competencia', 'folha');
create trigger registrar_movimentacao after insert or delete or update on fechamento_folha.folha_verbas for each row execute function registro.registrar_movimentacao('id', 'codigo');
create trigger registrar_movimentacao after insert or delete or update on fechamento_folha.folha_evolucao_leitores for each row execute function registro.registrar_movimentacao('matricula');
revoke all on sequence fechamento_folha.folha_extrato_arquivos_id_seq, fechamento_folha.folha_extrato_pessoas_id_seq, fechamento_folha.folha_extrato_verbas_id_seq, fechamento_folha.folha_verbas_id_seq from public, anon, authenticated;

-- ───────────── 4) A leitura da aba ─────────────
-- Sem matrícula: a lista de colaboradores. Com matrícula: a folha da pessoa, com somas, sinais, variações, cores e textos prontos. A tela não faz conta.
create function tata_plus.folha_evolucao(p_matricula text default null)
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
       where p.status = 'Ativo' and exists (select 1 from fechamento_folha.folha_extrato_pessoas x where x.matricula = p.matricula)));
  end if;

  with recursive tudo as (                            -- as linhas da pessoa em cada folha: pode haver mais de uma no mês (adiantamento, 13º, duas filiais)
    select a.competencia, a.folha, x.id, x.filial, x.unidade, nullif(btrim(x.cargo), '') as cargo, nullif(x.salario, 0) as salario, coalesce(x.fgts, 0) as fgts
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
                           case when not m.tem then 'sem folha' end), '')) as coluna
                    from mes m left join troca t on t.id = m.id
                  union all
                  select 2, a.ano, jsonb_build_object('id', a.ano, 'ano', a.ano, 'nome', a.ano, 'tipo', 'ano',
                           'marca', case when a.meses = 0 then 'sem folha' when a.meses = 1 then '1 mês' when a.meses < 12 then a.meses || ' meses' end,
                           'contra', case when a.comuns > 0 then (a.ano::integer - 1) || case when a.comuns < 12 then ', nos mesmos meses' else '' end end)
                    from (select m.ano, count(*) filter (where m.tem) as meses, count(*) filter (where m.com_antes) as comuns from mes m group by m.ano) a) c),
         (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome, 'valores', s.valores || vazio.meses, 'variacoes', s.variacoes) || x.mais
                    || case when x.id in ('bruto', 'liquido') then jsonb_build_object('cores', s.cores) else '{}' end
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
revoke all on function tata_plus.folha_evolucao(text) from public, anon;
grant execute on function tata_plus.folha_evolucao(text) to authenticated;

-- A aba no catálogo de acessos, para o admin poder esconder de alguém. Isso não libera os valores.
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo)
values ('governanca-kpis-rh-folha::evolucao', 'governanca-kpis-rh-folha', 'Evolução', 'aba', 8, true)
on conflict (aba_id) do nothing;
