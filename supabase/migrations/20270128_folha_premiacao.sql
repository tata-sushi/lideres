-- Folha de Pagamento › aba Premiação, de janeiro/2027 em diante. Roteiro: git-claude/folha-base-de-dados.md (Etapa 4).
-- Nenhum dado de pessoa e nenhum valor neste arquivo: tudo é lido no banco ou preenchido na página.
--
-- 1) premio_regras, premio_metas, premio_resultados e meta_pedidos — a regra de cada mês e unidade, as metas de cada departamento,
--    o que foi marcado na tela e o orçamento de pedidos.
-- 2) equipe_mes() e ausencias_mes() — a equipe e as ausências de todas as unidades, com as mesmas regras da gorjeta.
-- 3) premio_pessoa()                — a única conta do prêmio: as outras abas vão ler daqui.
-- 4) criar_regra()                  — cada mês guarda a sua regra; abrir um mês copia a do anterior.
-- 5) folha_premiacao(), folha_regra_salvar() e folha_premio_marcar() — o que a página usa.

-- Para se alguém mudou no banco as duas funções que este arquivo troca. Depois, guarda o que a aba Gorjeta lê hoje: nada nela pode mudar.
do $$
begin
  if exists (select 1 from (values ('rotina_diaria', '4ba99d24f91fedbcd3e4f5762812bbd6'), ('equipe_gorjeta', '4110cd426ee1ba22437f88326f54ac78')) v(nome, marca)
             where not exists (select 1 from pg_proc p where p.pronamespace = 'fechamento_folha'::regnamespace and p.proname = v.nome and md5(p.prosrc) = v.marca)) then
    raise exception 'rotina_diaria ou equipe_gorjeta mudou no banco: rever este arquivo antes de aplicar.';
  end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select c.competencia, tata_plus.folha_gorjeta(c.competencia) as lido from fechamento_folha.competencias c where c.competencia >= '2026-11';
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────── 1) Tabelas ─────────────
create table if not exists fechamento_folha.premio_regras (
  competencia        text not null references fechamento_folha.competencias (competencia),
  unidade            text not null,
  valor_ponto        numeric(14,2) not null,
  pct_min            numeric,                         -- faixas de pedidos, em % do orçamento do mês; só onde há delivery
  pct_max            numeric,
  faltas_zera        integer not null,                -- os três limites são iguais em todas as unidades
  atestados_desconta integer not null,
  atestados_zera     integer not null,
  atualizado_em      timestamptz,
  atualizado_por     text,
  primary key (competencia, unidade),
  constraint premio_regras_inicio  check (competencia >= '2027-01'),   -- antes disso é histórico: só o que foi pago
  constraint premio_regras_valor   check (valor_ponto >= 0),
  constraint premio_regras_pct     check (coalesce(pct_min > 0, true) and coalesce(pct_max > coalesce(pct_min, 0), true)),
  constraint premio_regras_limites check (faltas_zera >= 1 and atestados_desconta >= 1 and atestados_zera >= atestados_desconta)
);

create table if not exists fechamento_folha.premio_metas (
  id             bigint generated always as identity primary key,
  competencia    text not null,
  unidade        text not null,
  departamento   text not null,
  serie          uuid not null,                       -- a mesma meta tem a mesma série em todos os meses
  ordem          integer not null,
  nome           text not null,
  descricao      text,
  nivel          text not null,                       -- Individual: um resultado por pessoa; os outros: um só, para o departamento inteiro
  tipo           text not null,                       -- desconto: tira valor% do prêmio cheio; bonus: soma valor em R$ por ponto
  valor          numeric not null,
  automatica     text,                                -- de onde o resultado sai sozinho; nulo = marcada na tela
  atualizado_em  timestamptz,
  atualizado_por text,
  unique (competencia, serie),
  unique (id, competencia),
  foreign key (competencia, unidade) references fechamento_folha.premio_regras (competencia, unidade) on delete cascade,
  constraint premio_metas_nome       check (btrim(nome) <> '' and btrim(departamento) <> ''),
  constraint premio_metas_nivel      check (nivel in ('Individual', 'Departamento', 'Unidade')),
  constraint premio_metas_tipo       check (tipo in ('desconto', 'bonus')),
  constraint premio_metas_valor      check (valor > 0 and (tipo = 'bonus' or valor <= 100)),
  constraint premio_metas_automatica check (automatica is null or (automatica in ('faltas', 'atestados') and nivel = 'Individual')
                                                               or (automatica in ('ped-min', 'ped-meta') and nivel = 'Unidade'))
);

create table if not exists fechamento_folha.premio_resultados (
  id             bigint generated always as identity primary key,
  competencia    text not null,
  meta_id        bigint not null,
  matricula      text,                                -- nula = vale para o departamento inteiro
  resultado      text not null,
  atualizado_em  timestamptz,
  atualizado_por text,
  unique nulls not distinct (meta_id, matricula),
  foreign key (meta_id, competencia) references fechamento_folha.premio_metas (id, competencia) on delete cascade,
  constraint premio_resultados_resultado check (resultado in ('ok', 'nao', 'zera'))
);

-- Sem ligação com competencias: o ano inteiro é preenchido antes de os meses existirem.
create table if not exists fechamento_folha.meta_pedidos (
  competencia    text not null,
  unidade        text not null,
  orcado         integer not null,
  minimo         integer,                             -- só quando a faixa do mês é fixada à mão; vazio = sai dos percentuais da regra
  maximo         integer,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, unidade),
  constraint meta_pedidos_formato check (competencia ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  constraint meta_pedidos_unidade check (unidade in ('Itaim', 'Pinheiros', 'Poke - Pinheiros')),
  constraint meta_pedidos_valores check (orcado > 0 and coalesce(minimo >= 0, true) and coalesce(maximo > coalesce(minimo, 0), true))
);

-- Trava do orçamento: aceita mês que ainda não foi aberto e recusa só o fechado.
create or replace function fechamento_folha.travar_meta_pedidos()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare r record;
begin
  for r in select c.competencia, c.fechada from fechamento_folha.competencias c where c.competencia in (old.competencia, new.competencia) for share loop
    if r.fechada then raise exception 'O mês % está fechado e não pode ser alterado.', r.competencia; end if;
  end loop;
  return coalesce(new, old);
end $$;

-- As mesmas proteções das outras tabelas da Folha: acesso fechado, trava de mês, quem fez e histórico.
do $$
declare v_t text; v_chave text;
begin
  for v_t, v_chave in values ('premio_regras', $k$'competencia', 'unidade'$k$), ('premio_metas', $k$'competencia', 'id'$k$),
                             ('premio_resultados', $k$'competencia', 'meta_id', 'matricula'$k$), ('meta_pedidos', $k$'competencia', 'unidade'$k$) loop
    execute format('alter table fechamento_folha.%I enable row level security', v_t);
    execute format('create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.%I for each row execute function fechamento_folha.%I()',
                   v_t, case v_t when 'meta_pedidos' then 'travar_meta_pedidos' else 'travar_mes_fechado' end);
    execute format('create or replace trigger travar_truncate before truncate on fechamento_folha.%I for each statement execute function fechamento_folha.travar_mes_fechado()', v_t);
    execute format('create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.%I for each row execute function registro.carimbar_atualizacao()', v_t);
    execute format('create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.%I for each row execute function registro.registrar_movimentacao(%s)', v_t, v_chave);
    execute format('create or replace trigger registrar_truncate after truncate on fechamento_folha.%I for each statement execute function registro.registrar_truncate()', v_t);
  end loop;
end $$;

-- ───────────── 2) Equipe e ausências do mês, em todas as unidades ─────────────
-- Uma linha por trecho. Cargo que não existia em Cargos e Salários quando a base foi montada é procurado de novo na hora.
create or replace function fechamento_folha.equipe_mes(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, ponto_gorjeta numeric, ponto_premio numeric,
               inicio date, fim date, admissao date, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, btrim(p.nome), b.unidade, b.departamento, b.cargo, coalesce(b.cargo_id, k.cargo_id) is not null,
         coalesce(b.ponto_gorjeta, k.ponto_gorjeta, 0), coalesce(b.ponto_premio, k.ponto_premio, 0),
         b.inicio, b.fim, p.data_admissao, case when p.status = 'Inativo' then p.data_demissao end
    from fechamento_folha.pessoa_mes b
    join tata_plus.profiles p on p.matricula = b.matricula
    left join lateral (select c.cargo_id, c.ponto_gorjeta, c.ponto_premio from dp_rh.cargos c
                        where b.cargo_id is null
                          and fechamento_folha.chave_cargo(c.cargo_id) = fechamento_folha.chave_cargo(b.cargo || '-' || b.departamento || '-' || b.unidade)
                        order by c.cargo_id limit 1) k on true
   where b.competencia = p_competencia;
$$;

-- A gorjeta passa a ler a mesma equipe, só de Itaim e Pinheiros. O resultado é igual ao de antes.
create or replace function fechamento_folha.equipe_gorjeta(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, tem_cargo boolean, pontos numeric,
               inicio date, fim date, admissao date, demissao date)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.tem_cargo, e.ponto_gorjeta, e.inicio, e.fim, e.admissao, e.demissao
    from fechamento_folha.equipe_mes(p_competencia) e
   where e.unidade in ('Itaim', 'Pinheiros');
$$;

-- Só os dias com registro, dentro do tempo da pessoa na empresa. Vale o ajuste manual e, sem ele, o absenteísmo com a resposta do líder.
-- codigo nulo = ausência que ainda não tem regra.
create or replace function fechamento_folha.ausencias_mes(p_competencia text)
returns table (matricula text, unidade text, data date, codigo text, motivo text, manual boolean, respondida boolean)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select b.matricula, b.unidade, d::date, coalesce(m.codigo, fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)),
         case when fechamento_folha.codigo_ausencia(a.devolutiva) is not null then a.devolutiva else a.tipo end,
         m.codigo is not null, coalesce(btrim(a.devolutiva) <> '', false)
    from fechamento_folha.pessoa_mes b
    cross join generate_series(b.inicio, b.fim, interval '1 day') d
    left join fechamento_folha.presenca_dia m on m.data = d::date and m.matricula = b.matricula and m.unidade = b.unidade and m.origem = 'manual'
    left join dp_rh.ausencias a on a.data_falta = d::date and a.matricula = b.matricula and not coalesce(a.excluido, false)
   where b.competencia = p_competencia and (m.codigo is not null or a.matricula is not null);
$$;

-- ───────────── 3) Conta do prêmio ─────────────
-- Faixas dos meses com orçamento, arredondadas como na página. Mês que ainda não foi aberto usa a última regra da unidade.
create or replace function fechamento_folha.faixa_pedidos()
returns table (competencia text, unidade text, minimo integer, maximo integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select q.competencia, q.unidade, coalesce(q.minimo, floor(round(q.orcado * r.pct_min / 100, 2))::integer), coalesce(q.maximo, ceil(round(q.orcado * r.pct_max / 100, 2))::integer)
    from fechamento_folha.meta_pedidos q
    left join lateral (select x.pct_min, x.pct_max from fechamento_folha.premio_regras x
                        where x.unidade = q.unidade and x.competencia <= q.competencia order by x.competencia desc limit 1) r on true;
$$;

-- Prêmio = (pontos × valor do ponto − descontos + bônus) × dias na unidade ÷ dias do período. Nunca negativo. Demissão no período zera.
-- Uma linha por pessoa e unidade. Cada meta é tudo ou nada; o que falta apurar não desconta. O resultado marcado vale mais que o
-- automático, menos nos pedidos, que são da unidade inteira.
create or replace function fechamento_folha.premio_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, pontos numeric, admissao date, demissao date, dias integer, dias_periodo integer,
               cheio numeric, descontos numeric, bonus numeric, premio numeric, zerado_por text, falta_apurar boolean, metas jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, a.inicio as antes_inicio, a.fim as antes_fim
      from fechamento_folha.competencias c
      left join fechamento_folha.competencias a on a.fim = c.inicio - 1
     where c.competencia = p_competencia
  ),
  aus as materialized (select * from fechamento_folha.ausencias_mes(p_competencia)),
  conta as (                                          -- contam no mês inteiro, mesmo com troca de unidade
    select a.matricula, count(*) filter (where a.codigo = 'F') as faltas, count(*) filter (where a.codigo = 'S') as suspensoes, count(*) filter (where a.codigo = 'A') as atestados
      from aus a group by a.matricula
  ),
  antes as (                                          -- atestados do período anterior: do absenteísmo, para não mudarem quando aquele mês for gravado
    select x.matricula, count(*) as atestados
      from mes join dp_rh.ausencias x on x.data_falta between mes.antes_inicio and mes.antes_fim and not coalesce(x.excluido, false)
     where coalesce(fechamento_folha.codigo_ausencia(x.devolutiva), fechamento_folha.codigo_ausencia(x.tipo)) = 'A'
     group by x.matricula
  ),
  parado as (                                         -- INSS, suspensão de contrato e licença-maternidade não contam como dia, igual à gorjeta
    select a.matricula, a.unidade, count(*) as dias from aus a
     where a.codigo = 'AF' or (a.codigo = 'L' and a.motivo ~* 'maternidade') group by a.matricula, a.unidade
  ),
  base as (
    select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.ponto_premio as pontos, e.admissao, e.demissao,
           (sum(e.fim - e.inicio + 1) over (partition by e.matricula, e.unidade) - coalesce(p.dias, 0))::integer as dias, mes.fim - mes.inicio + 1 as dias_periodo,
           round(e.ponto_premio * coalesce(r.valor_ponto, 0), 2) as cheio, r.faltas_zera, r.atestados_desconta, r.atestados_zera,
           case when e.demissao between mes.inicio and mes.fim then 'Demissão em ' || to_char(e.demissao, 'DD/MM/YYYY') end as saiu
      from fechamento_folha.equipe_mes(p_competencia) e
      cross join mes
      left join parado p on p.matricula = e.matricula and p.unidade = e.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = e.unidade
     where e.ponto_premio > 0
     order by e.matricula, e.unidade, e.inicio desc
  ),
  apurada as (                                        -- uma linha por pessoa e meta do departamento dela
    select b.matricula, b.unidade, b.pontos, b.cheio, m.id, m.ordem, m.nome, m.tipo, m.valor, x.resultado as manual, a.detalhe, coalesce(x.resultado, a.resultado) as resultado
      from base b
      join fechamento_folha.premio_metas m on m.competencia = p_competencia and m.unidade = b.unidade and m.departamento = b.departamento
      left join conta c on c.matricula = b.matricula
      left join antes q on q.matricula = b.matricula
      left join fechamento_folha.faturamento_mes f on f.competencia = p_competencia and f.unidade = b.unidade
      left join fechamento_folha.faixa_pedidos() p on p.competencia = p_competencia and p.unidade = b.unidade
      left join fechamento_folha.premio_resultados x on x.meta_id = m.id and x.matricula is not distinct from case m.nivel when 'Individual' then b.matricula end
                                                    and coalesce(m.automatica not like 'ped%', true)
      cross join lateral (select coalesce(c.faltas, 0) as faltas, coalesce(c.suspensoes, 0) as suspensoes, coalesce(c.atestados, 0) + coalesce(q.atestados, 0) as atestados) n
      cross join lateral (
        select case m.automatica
                 when 'faltas'    then case when n.faltas >= b.faltas_zera then 'zera' when n.faltas + n.suspensoes > 0 then 'nao' else 'ok' end
                 when 'atestados' then case when n.atestados >= b.atestados_zera then 'zera' when n.atestados >= b.atestados_desconta then 'nao' else 'ok' end
                 when 'ped-min'   then case when f.pedidos > p.minimo then 'ok' when f.pedidos <= p.minimo then 'nao' end
                 when 'ped-meta'  then case when f.pedidos >= p.maximo then 'ok' when f.pedidos < p.maximo then 'nao' end end as resultado,
               case when m.automatica = 'faltas' then n.faltas || case when n.faltas > 1 then ' faltas' else ' falta' end || ' e ' || n.suspensoes || case when n.suspensoes > 1 then ' suspensões' else ' suspensão' end
                    when m.automatica = 'atestados' then n.atestados || case when n.atestados > 1 then ' dias' else ' dia' end || ' de atestado, com o período anterior'
                    when m.automatica like 'ped%' then case when f.pedidos is null then 'Falta lançar os pedidos do mês' when p.minimo is null or p.maximo is null then 'Falta o orçamento ou os percentuais de pedidos'
                                                            else translate(to_char(f.pedidos, 'FM999,999,990'), ',', '.') || ' pedidos' end end as detalhe) a
  ),
  meta as (
    select x.*, case when x.tipo = 'bonus' and x.resultado = 'ok' then round(x.pontos * x.valor, 2) when x.tipo = 'desconto' and x.resultado = 'nao' then round(x.cheio * x.valor / 100, 2) else 0 end as conta
      from apurada x
  ),
  total as (
    select m.matricula, m.unidade, sum(m.conta) filter (where m.tipo = 'desconto') as descontos, sum(m.conta) filter (where m.tipo = 'bonus') as bonus,
           string_agg(m.nome, ', ' order by m.ordem) filter (where m.resultado = 'zera') as zerado, bool_or(m.resultado is null) as falta,
           jsonb_agg(jsonb_build_object('meta_id', m.id, 'resultado', m.resultado, 'manual', m.manual, 'detalhe', m.detalhe, 'valor', m.conta) order by m.ordem) as metas
      from meta m group by m.matricula, m.unidade
  )
  select b.matricula, b.nome, b.unidade, b.departamento, b.cargo, b.pontos, b.admissao, b.demissao, b.dias, b.dias_periodo, b.cheio, v.descontos, v.bonus,
         case when v.zerado is null then round(greatest(0, b.cheio - v.descontos + v.bonus) * b.dias / b.dias_periodo, 2) else 0 end,
         v.zerado, v.zerado is null and b.dias > 0 and coalesce(t.falta, false), coalesce(t.metas, '[]')
    from base b
    left join total t on t.matricula = b.matricula and t.unidade = b.unidade
    cross join lateral (select coalesce(t.descontos, 0) as descontos, coalesce(t.bonus, 0) as bonus, coalesce(b.saiu, t.zerado) as zerado) v;
$$;

-- O que falta acertar no cadastro e pode mudar o prêmio de alguém. p_quem: só estas matrículas (nulo = todas).
create or replace function fechamento_folha.pendencias_premio(p_competencia text, p_quem text[] default null)
returns table (tipo text, unidade text, nome text, texto text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with equipe as (                                    -- depende: tem prêmio e uma meta que sai das faltas ou dos atestados
    select e.*, e.ponto_premio > 0 and exists (select 1 from fechamento_folha.premio_metas m where m.competencia = p_competencia and m.unidade = e.unidade
                                                  and m.departamento = e.departamento and m.automatica in ('faltas', 'atestados')) as depende
      from fechamento_folha.equipe_mes(p_competencia) e where p_quem is null or e.matricula = any(p_quem)
  ),
  aberto as (
    select e.nome, a.* from equipe e
      join fechamento_folha.ausencias_mes(p_competencia) a on a.matricula = e.matricula and a.unidade = e.unidade and a.data between e.inicio and e.fim
     where e.depende and not a.manual
  )
  select 'Cargo sem pontos', e.unidade, e.nome,
         'O cargo ' || coalesce(e.cargo, '(vazio)') || ', em ' || coalesce(e.departamento, '(vazio)') || ', não está em Cargos e Salários. Até lá, a pessoa fica sem prêmio.'
    from equipe e where not e.tem_cargo
  union all
  select 'Falta sem devolutiva', a.unidade, a.nome, 'Conta como falta em ' || string_agg(to_char(a.data, 'DD/MM'), ', ' order by a.data) || '.'
    from aberto a where a.codigo = 'F' and not a.respondida group by a.matricula, a.nome, a.unidade
  union all
  select 'Ausência sem regra', a.unidade, a.nome, coalesce(a.motivo, '(vazio)') || ' em ' || string_agg(to_char(a.data, 'DD/MM'), ', ' order by a.data) || '. Não desconta.'
    from aberto a where a.codigo is null group by a.matricula, a.nome, a.unidade, a.motivo
  union all
  select 'Suspensão sem o dia no absenteísmo', e.unidade, e.nome,
         'Sanção de ' || to_char(s.data_ocorrencia, 'DD/MM') || ', ' || s.dias_suspensao || case when s.dias_suspensao = 1 then ' dia' else ' dias' end || '. Falta o dia em que foi cumprida.'
    from equipe e
    join dp_rh.sancoes s on s.matricula = e.matricula and s.data_ocorrencia between e.inicio and e.fim
   where e.depende and fechamento_folha.codigo_ausencia(s.tipo_sancao) = 'S' and s.dias_suspensao > 0
     and not exists (select 1 from dp_rh.ausencias a
                      where a.matricula = s.matricula and a.data_falta between s.data_ocorrencia - 3 and s.data_ocorrencia + 15 and not coalesce(a.excluido, false)
                        and coalesce(fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)) = 'S')
     and not exists (select 1 from fechamento_folha.presenca_dia m
                      where m.matricula = s.matricula and m.codigo = 'S' and m.data between s.data_ocorrencia - 3 and s.data_ocorrencia + 15);
$$;

-- ───────────── 4) Regra e etapa do mês ─────────────
-- Cria a regra das unidades que ainda não têm: copia a do mês anterior ou, na primeira vez, começa com o valor do ponto de Cargos e
-- Salários, os limites da tela aprovada e nenhuma meta.
create or replace function fechamento_folha.criar_regra(p_competencia text)
returns void
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_un text; v_antes text;
begin
  for v_un in select e.unidade from fechamento_folha.equipe_mes(p_competencia) e where e.ponto_premio > 0
              union select r.unidade from fechamento_folha.premio_regras r where r.competencia < p_competencia
              except select r.unidade from fechamento_folha.premio_regras r where r.competencia = p_competencia loop
    select max(r.competencia) into v_antes from fechamento_folha.premio_regras r where r.unidade = v_un and r.competencia < p_competencia;
    if v_antes is not null then
      insert into fechamento_folha.premio_regras (competencia, unidade, valor_ponto, pct_min, pct_max, faltas_zera, atestados_desconta, atestados_zera)
      select p_competencia, r.unidade, r.valor_ponto, r.pct_min, r.pct_max, r.faltas_zera, r.atestados_desconta, r.atestados_zera
        from fechamento_folha.premio_regras r where r.competencia = v_antes and r.unidade = v_un;
      insert into fechamento_folha.premio_metas (competencia, unidade, departamento, serie, ordem, nome, descricao, nivel, tipo, valor, automatica)
      select p_competencia, m.unidade, m.departamento, m.serie, m.ordem, m.nome, m.descricao, m.nivel, m.tipo, m.valor, m.automatica
        from fechamento_folha.premio_metas m where m.competencia = v_antes and m.unidade = v_un order by m.id;
    else                                              -- unidade nova no meio do caminho: os limites são os das outras
      insert into fechamento_folha.premio_regras (competencia, unidade, valor_ponto, faltas_zera, atestados_desconta, atestados_zera)
      select p_competencia, v_un,
             coalesce((select l.valor_pt_premio from dp_rh.cargos_loja_pontos l join fechamento_folha.competencias c on c.competencia = p_competencia
                        where l.loja_nome = v_un and l.vigente_desde <= c.fim and l.valor_pt_premio is not null order by l.vigente_desde desc, l.created_at desc limit 1), 0),
             coalesce(max(r.faltas_zera), 3), coalesce(max(r.atestados_desconta), 3), coalesce(max(r.atestados_zera), 4)
        from fechamento_folha.premio_regras r where r.competencia = p_competencia;
    end if;
  end loop;
end $$;

-- A rotina das 8h40 passa a criar também a regra do prêmio. O resto é igual.
create or replace function fechamento_folha.rotina_diaria(p_hoje date default (now() at time zone 'America/Sao_Paulo')::date)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_fim date; v_novo date; v_lotacoes integer; v_base jsonb := '{}'; r record;
begin
  loop                                                -- abre o mês que começou: do dia 16 ao dia 15
    select max(c.fim) into v_fim from fechamento_folha.competencias c;
    exit when v_fim is null or v_fim >= p_hoje;
    v_novo := (v_fim + interval '1 month')::date;
    insert into fechamento_folha.competencias (competencia, inicio, fim)
    values (to_char(v_novo, 'YYYY-MM'), v_fim + 1, v_novo);
    insert into fechamento_folha.etapas (competencia, etapa)
    select to_char(v_novo, 'YYYY-MM'), e from unnest(array['gorjeta', 'premiacao', 'lancamentos']) e;
  end loop;

  v_lotacoes := fechamento_folha.atualizar_lotacoes();

  for r in select c.competencia from fechamento_folha.competencias c
            where c.competencia >= '2026-12'          -- antes disso, a base é a da planilha (resultado_mes)
              and c.inicio <= p_hoje
              and fechamento_folha.competencia_aberta(c.competencia)
            order by c.inicio loop
    v_base := v_base || jsonb_build_object(r.competencia, fechamento_folha.montar_base(r.competencia));
    if r.competencia >= '2027-01' then perform fechamento_folha.criar_regra(r.competencia); end if;
  end loop;
  return jsonb_build_object('dia', p_hoje, 'lotacoes', v_lotacoes, 'base', v_base);
end $$;

-- Mês que a aba abre quando a página não diz qual: o aberto mais antigo a partir de janeiro/2027 ou, se não houver, o último.
create or replace function fechamento_folha.mes_padrao()
returns text
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select coalesce(min(c.competencia) filter (where c.competencia >= '2027-01' and not c.fechada), max(c.competencia)) from fechamento_folha.competencias c;
$$;

create or replace function fechamento_folha.etapa_aberta(p_competencia text, p_etapa text)
returns boolean
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  select p_competencia >= '2027-01'
     and exists (select 1 from fechamento_folha.competencias c where c.competencia = p_competencia and not c.fechada)
     and not exists (select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = p_etapa and e.concluida);
$$;

-- Usada por toda gravação das abas calculadas: segura o mês até o fim e, se não puder mudar, diz por quê.
create or replace function fechamento_folha.exigir_etapa_aberta(p_competencia text, p_etapa text)
returns void
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if not fechamento_folha.competencia_aberta(p_competencia) then raise exception 'Este mês está fechado ou ainda não começou.'; end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para mudar de janeiro de 2027 em diante.'; end if;
  if not fechamento_folha.etapa_aberta(p_competencia, p_etapa) then
    raise exception 'A etapa % deste mês está concluída. Reabra em Fechamento para mudar.', case p_etapa when 'premiacao' then 'Premiação' when 'lancamentos' then 'Lançamentos' else 'Gorjeta' end;
  end if;
end $$;

-- ───────────── 5) Funções da página ─────────────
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
  v_aberta  boolean;
  v_ano     integer;
  v_pessoas jsonb;
  v_unid    jsonb;
  c         fechamento_folha.competencias%rowtype;
begin
  if tata_plus.gov_tenho_acesso('governanca-kpis-rh-folha') is not true then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  if p_competencia < '2027-01' then raise exception 'A Premiação começa em janeiro de 2027.'; end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;
  v_aberta := fechamento_folha.etapa_aberta(c.competencia, 'premiacao');
  v_ano    := left(c.competencia, 4)::integer;

  with gente as materialized (select * from fechamento_folha.premio_pessoa(c.competencia)),
  metas as (                                          -- todos os departamentos com alguém no prêmio, mesmo sem meta
    select d.unidade, d.departamento,
           coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nome', m.nome, 'descricao', m.descricao, 'nivel', m.nivel, 'tipo', m.tipo, 'valor', case when v_valor or m.tipo = 'desconto' then m.valor end,
                                                 'automatica', m.automatica, 'ordem', m.ordem) order by m.ordem) filter (where m.id is not null), '[]') as metas
      from (select g.unidade, g.departamento from gente g union select x.unidade, x.departamento from fechamento_folha.premio_metas x where x.competencia = c.competencia) d
      left join fechamento_folha.premio_metas m on m.competencia = c.competencia and m.unidade = d.unidade and m.departamento = d.departamento
     group by d.unidade, d.departamento
  )
  select (select coalesce(jsonb_agg(case when v_valor then to_jsonb(g) else to_jsonb(g) || jsonb_build_object('cheio', null, 'descontos', null, 'bonus', null, 'premio', null,
                    'metas', (select coalesce(jsonb_agg(x || '{"valor": null}' order by n), '[]') from jsonb_array_elements(g.metas) with ordinality k(x, n))) end order by g.nome, g.unidade), '[]')
            from gente g where v_todas or g.matricula = any(v_sub)),
         (select coalesce(jsonb_agg(jsonb_build_object('unidade', r.unidade, 'valor_ponto', case when v_valor then r.valor_ponto end, 'pct_min', r.pct_min, 'pct_max', r.pct_max, 'pedidos', f.pedidos,
                    'departamentos', (select coalesce(jsonb_agg(jsonb_build_object('departamento', t.departamento, 'metas', t.metas) order by t.departamento), '[]') from metas t where t.unidade = r.unidade)) order by r.unidade), '[]')
            from fechamento_folha.premio_regras r
            left join fechamento_folha.faturamento_mes f on f.competencia = r.competencia and f.unidade = r.unidade
           where r.competencia = c.competencia)
    into v_pessoas, v_unid;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'editar',       v_aberta and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio'), false),
    'editar_regra', v_aberta and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-regra-premio'), false),
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
                from fechamento_folha.competencias k where k.competencia >= '2027-01'),
    'limites', (select jsonb_build_object('faltas_zera', r.faltas_zera, 'atestados_desconta', r.atestados_desconta, 'atestados_zera', r.atestados_zera)
                  from fechamento_folha.premio_regras r where r.competencia = c.competencia limit 1),
    'unidades', v_unid,
    'orcamento', (select coalesce(jsonb_agg(jsonb_build_object('competencia', q.competencia, 'unidade', q.unidade, 'orcado', q.orcado, 'minimo', q.minimo, 'maximo', q.maximo) order by q.competencia, q.unidade), '[]')
                    from fechamento_folha.meta_pedidos q where left(q.competencia, 4)::integer between v_ano - 1 and v_ano + 1),
    'pessoas', v_pessoas,
    'pendencias', (select coalesce(jsonb_agg(to_jsonb(p) order by p.tipo, p.nome), '[]')
                     from fechamento_folha.pendencias_premio(c.competencia, case when not v_todas then v_sub end) p));
end $$;

-- Grava só o que veio, no mês e nos próximos em aberto. Em cada departamento enviado, a lista de metas é a lista nova inteira: com id,
-- a meta continua e mantém as marcações; sem id, é nova; a que não vier sai. Qualquer erro desfaz tudo.
create or replace function tata_plus.folha_regra_salvar(p_competencia text, p_dados jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare
  v_meses text[];
  v_un    text;
  v_dep   text;
  v_texto text;
  u       jsonb;
  d       jsonb;
  q       jsonb;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::editar-regra-premio') is not true then
    raise exception 'Você não tem permissão para editar a regra do prêmio.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then   -- sem ver os valores, gravaria às cegas
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'premiacao');
  select array_agg(c.competencia) into v_meses from fechamento_folha.competencias c
   where c.competencia >= p_competencia and fechamento_folha.etapa_aberta(c.competencia, 'premiacao');
  perform 1 from fechamento_folha.premio_regras r where r.competencia = any(v_meses) order by r.competencia, r.unidade for update;   -- duas pessoas salvando: uma de cada vez

  u := p_dados -> 'limites';
  if jsonb_typeof(u) = 'object' then                  -- iguais em todas as unidades
    update fechamento_folha.premio_regras r
       set faltas_zera        = case when u ? 'faltas_zera'        then (u ->> 'faltas_zera')::integer        else r.faltas_zera end,
           atestados_desconta = case when u ? 'atestados_desconta' then (u ->> 'atestados_desconta')::integer else r.atestados_desconta end,
           atestados_zera     = case when u ? 'atestados_zera'     then (u ->> 'atestados_zera')::integer     else r.atestados_zera end
     where r.competencia = any(v_meses);
  end if;

  for u in select x from jsonb_array_elements(coalesce(p_dados -> 'unidades', '[]')) x loop
    v_un := u ->> 'unidade';
    if u ? 'valor_ponto' and ((u ->> 'valor_ponto')::numeric > 0) is not true then raise exception '%: informe o valor do ponto.', v_un; end if;
    update fechamento_folha.premio_regras r
       set valor_ponto = case when u ? 'valor_ponto' then (u ->> 'valor_ponto')::numeric else r.valor_ponto end,
           pct_min     = case when u ? 'pct_min'     then (u ->> 'pct_min')::numeric     else r.pct_min end,
           pct_max     = case when u ? 'pct_max'     then (u ->> 'pct_max')::numeric     else r.pct_max end
     where r.competencia = any(v_meses) and r.unidade = v_un;
    if not found then raise exception 'Unidade não encontrada.'; end if;

    for d in select x from jsonb_array_elements(coalesce(u -> 'departamentos', '[]')) x loop
      v_dep := d ->> 'departamento';
      with nova as materialized (
        select n.ordem, coalesce(m.serie, gen_random_uuid()) as serie, btrim(n.x ->> 'nome') as nome, nullif(btrim(n.x ->> 'descricao'), '') as descricao,
               case when a.automatica in ('faltas', 'atestados') then 'Individual' when a.automatica is not null then 'Unidade' else n.x ->> 'nivel' end as nivel,
               n.x ->> 'tipo' as tipo, (n.x ->> 'valor')::numeric as valor, a.automatica
          from jsonb_array_elements(coalesce(d -> 'metas', '[]')) with ordinality n(x, ordem)
          left join fechamento_folha.premio_metas m on m.id::text = n.x ->> 'id' and m.competencia = p_competencia and m.unidade = v_un and m.departamento = v_dep
          cross join lateral (select case when n.x ? 'automatica' then nullif(n.x ->> 'automatica', '') else m.automatica end as automatica) a
      ),
      sai as (
        delete from fechamento_folha.premio_metas m
         where m.competencia = any(v_meses) and m.unidade = v_un and m.departamento = v_dep and not exists (select 1 from nova n where n.serie = m.serie)
      )
      insert into fechamento_folha.premio_metas as t (competencia, unidade, departamento, serie, ordem, nome, descricao, nivel, tipo, valor, automatica)
      select c, v_un, v_dep, n.serie, n.ordem, n.nome, n.descricao, n.nivel, n.tipo, n.valor, n.automatica from nova n cross join unnest(v_meses) c order by c, n.ordem
      on conflict (competencia, serie) do update
        set (ordem, nome, descricao, nivel, tipo, valor, automatica) = (excluded.ordem, excluded.nome, excluded.descricao, excluded.nivel, excluded.tipo, excluded.valor, excluded.automatica)
      where (t.ordem, t.nome, t.descricao, t.nivel, t.tipo, t.valor, t.automatica)
            is distinct from (excluded.ordem, excluded.nome, excluded.descricao, excluded.nivel, excluded.tipo, excluded.valor, excluded.automatica);
    end loop;
  end loop;

  for q in select x from jsonb_array_elements(coalesce(p_dados -> 'pedidos', '[]')) x loop   -- mês que ainda não foi aberto também vale
    if exists (select 1 from fechamento_folha.competencias c where c.competencia = q ->> 'competencia') then
      perform fechamento_folha.exigir_etapa_aberta(q ->> 'competencia', 'premiacao');
    end if;
    if coalesce((q ->> 'orcado')::integer, 0) = 0 then
      if coalesce(q ->> 'minimo', q ->> 'maximo') is not null then raise exception '%, %: a faixa fixada precisa do orçamento do mês.', q ->> 'unidade', q ->> 'competencia'; end if;
      delete from fechamento_folha.meta_pedidos t where t.competencia = q ->> 'competencia' and t.unidade = q ->> 'unidade';
    else
      insert into fechamento_folha.meta_pedidos (competencia, unidade, orcado, minimo, maximo)
      values (q ->> 'competencia', q ->> 'unidade', (q ->> 'orcado')::integer, (q ->> 'minimo')::integer, (q ->> 'maximo')::integer)
      on conflict (competencia, unidade) do update set orcado = excluded.orcado, minimo = excluded.minimo, maximo = excluded.maximo;
    end if;
  end loop;

  select m.unidade || ', ' || m.departamento into v_texto from fechamento_folha.premio_metas m where m.competencia = any(v_meses) and m.tipo = 'desconto'
   group by m.competencia, m.unidade, m.departamento having sum(m.valor) <> 100 limit 1;
  if found then raise exception '%: os descontos precisam somar 100%%.', v_texto; end if;
  select f.unidade || ', ' || f.competencia into v_texto from fechamento_folha.faixa_pedidos() f where f.competencia >= p_competencia and f.maximo <= f.minimo limit 1;
  if found then raise exception '%: o máximo de pedidos precisa ser maior que o mínimo.', v_texto; end if;
  return jsonb_build_object('ok', true);
exception when integrity_constraint_violation or data_exception then   -- a trava da tabela que recusou vira uma frase
  get stacked diagnostics v_texto = constraint_name;
  raise exception '%', case v_texto when 'premio_regras_limites' then 'Faltas e atestados: use 1 ou mais. Perder tudo por atestados não pode ser com menos dias que o desconto.'
                                    when 'premio_regras_pct'     then 'Pedidos: o percentual do máximo precisa ser maior que o do mínimo, e os dois maiores que zero.'
                                    when 'premio_metas_nome'     then 'Dê um nome para cada meta.'
                                    when 'premio_metas_valor'    then 'O valor de cada meta precisa ser maior que zero, e o desconto vai até 100%.'
                                    when 'meta_pedidos_valores'  then 'Pedidos: o máximo precisa ser maior que o mínimo.'
                                    else 'Há um campo inválido. Confira e salve de novo.' end;
end $$;

-- Marca o resultado de uma meta: de uma pessoa ou, com a matrícula nula, do departamento inteiro. Sem resultado, volta ao automático ou a
-- "falta apurar".
create or replace function tata_plus.folha_premio_marcar(p_competencia text, p_meta_id bigint, p_matricula text, p_resultado text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_gente text[]; m fechamento_folha.premio_metas%rowtype;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio') is not true then
    raise exception 'Você não tem permissão para marcar o prêmio.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'premiacao');
  select * into m from fechamento_folha.premio_metas x where x.id = p_meta_id and x.competencia = p_competencia;
  if not found then raise exception 'Esta meta não existe mais neste mês. Atualize a página.'; end if;
  if m.automatica like 'ped%' then raise exception 'O resultado dos pedidos sai sozinho e não pode ser marcado.'; end if;
  if p_resultado not in ('ok', 'nao') and not (p_resultado = 'zera' and m.automatica is not null and m.tipo = 'desconto') then raise exception 'Resultado inválido para esta meta.'; end if;

  -- de quem é o prêmio que muda
  select array_agg(e.matricula) into v_gente from fechamento_folha.equipe_mes(p_competencia) e
   where e.unidade = m.unidade and e.departamento = m.departamento and e.ponto_premio > 0 and (m.nivel <> 'Individual' or e.matricula = p_matricula);
  if v_gente is null or (m.nivel = 'Individual') <> (p_matricula is not null) then raise exception 'Esta meta não é desta pessoa. Atualize a página.'; end if;
  if (dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) or v_gente <@ tata_plus.minha_subarvore()) is not true then
    raise exception '%', case when m.nivel = 'Individual' then 'Esta pessoa não é da sua equipe.' else 'Esta meta vale para o departamento inteiro, e nem todos são da sua equipe.' end using errcode = '42501';
  end if;

  if p_resultado is null then
    delete from fechamento_folha.premio_resultados x where x.meta_id = m.id and x.matricula is not distinct from p_matricula;
  else
    insert into fechamento_folha.premio_resultados (competencia, meta_id, matricula, resultado) values (p_competencia, m.id, p_matricula, p_resultado)
    on conflict (meta_id, matricula) do update set resultado = excluded.resultado;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- ───────────── 6) Acesso ─────────────
revoke all on all tables    in schema fechamento_folha from public, anon, authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;
revoke all on function tata_plus.folha_premiacao(text), tata_plus.folha_regra_salvar(text, jsonb), tata_plus.folha_premio_marcar(text, bigint, text, text) from public, anon;
grant execute on function tata_plus.folha_premiacao(text), tata_plus.folha_regra_salvar(text, jsonb), tata_plus.folha_premio_marcar(text, bigint, text, text) to authenticated;
delete from tata_plus.governanca_abas where aba_id = 'governanca-kpis-rh-folha::orcamento-pedidos';   -- o orçamento faz parte da regra: sem uso

-- ───────────── 7) Primeira carga e conferência ─────────────
-- Janeiro/2027 começa com o valor do ponto vigente e sem metas: a regra é preenchida na página.
select fechamento_folha.criar_regra('2027-01');

-- Se algo não bater, nada desta migration fica.
do $$
declare v_n integer; v_lido jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  select count(*) into v_n from folha_antes a where a.lido is distinct from tata_plus.folha_gorjeta(a.competencia);
  if v_n > 0 then raise exception 'A aba Gorjeta mudou em % mês(es).', v_n; end if;

  -- faltas, suspensões e atestados iguais aos da gorjeta para quem recebe as duas
  select count(*) into v_n
    from (select a.matricula, a.data, a.codigo from fechamento_folha.apuracao('2027-01') a where a.codigo in ('F', 'S', 'A')) g
    full join (select a.matricula, a.data, a.codigo from fechamento_folha.ausencias_mes('2027-01') a join fechamento_folha.equipe_gorjeta('2027-01') e
                 on e.matricula = a.matricula and e.unidade = a.unidade and a.data between e.inicio and e.fim and e.pontos > 0 where a.codigo in ('F', 'S', 'A')) p using (matricula, data, codigo)
   where g.matricula is null or p.matricula is null;
  if v_n > 0 then raise exception 'Prêmio e gorjeta contam as ausências de jeito diferente em % dia(s).', v_n; end if;

  -- todos com ponto de prêmio, uma vez por unidade; sem metas, o prêmio é o cheio pelos dias
  select count(*) into v_n
    from (select distinct e.matricula, e.unidade from fechamento_folha.equipe_mes('2027-01') e where e.ponto_premio > 0) e
    full join fechamento_folha.premio_pessoa('2027-01') p using (matricula, unidade)
   where e.matricula is null or p.matricula is null or not p.cheio > 0 or p.falta_apurar
      or p.premio <> case when p.demissao between '2026-12-16' and '2027-01-15' then 0 else round(p.cheio * p.dias / p.dias_periodo, 2) end;
  if v_n > 0 then raise exception 'O prêmio de % pessoa(s) não fecha.', v_n; end if;

  v_lido := tata_plus.folha_premiacao();
  if v_lido ->> 'competencia' <> '2027-01' or jsonb_array_length(v_lido -> 'pessoas') <> (select count(*) from fechamento_folha.premio_pessoa('2027-01')) then
    raise exception 'A leitura da aba Premiação não bate com a conta.';
  end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes;
