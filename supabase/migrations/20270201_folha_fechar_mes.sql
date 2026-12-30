-- Folha de Pagamento › Fechamento e KPIs: conferir, concluir etapas, fechar o mês e guardar a foto dele. Roteiro: git-claude/folha-base-de-dados.md (Etapa 6).
-- Regras do usuário (30/12/2026):
-- 1) Mês fechado mostra sempre o mesmo, em todas as abas, mesmo que depois mudem cadastro, cargos, absenteísmo, contrato ou regra. Não reabre.
-- 2) Para fechar: período terminado, três etapas concluídas, todos conferidos, nada a enviar à contabilidade e o total da tela igual ao do servidor. Um mês fecha depois do outro.
-- 3) Quem é PJ na aba Direitos sai do Fechamento, dos KPIs e dos Lançamentos. Nas outras abas nada muda.
-- Nenhum dado de pessoa neste arquivo.

-- Para se alguém mudou no banco uma função que este arquivo troca. Depois, guarda o que as abas leem hoje.
do $$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.apuracao(text)', '0c8bdd5bde0b1071b331a78f06cdb25b'), ('fechamento_folha.premio_pessoa(text)', '944e9864fc1d45f8676f9148dddc0d7c'),
                 ('fechamento_folha.pagamento_pessoa(text)', '4af9e70a018179295a181bdbef070696'), ('fechamento_folha.itens_mes(text,boolean)', '4b05870ad3d3d40dd1c2fa84bcd186fe'),
                 ('fechamento_folha.excluir_item(text,bigint)', '211c035d0fa74f37b81d8cb5f072a70b'), ('fechamento_folha.atualizar_lotacoes()', '73f03b077671f80b8ede03d2d2975a82'),
                 ('fechamento_folha.montar_base(text)', '0bdce67510a2b7ca823a0cdd6bde5550'),
                 ('tata_plus.folha_fechamento(text)', 'ea50e352f0e98c42086e18b84ace97fb'), ('tata_plus.folha_premiacao(text)', '1a992bef6a4e3ec910d4f79172ef1d51'),
                 ('tata_plus.folha_gorjeta(text)', 'e6e34237877311fd3c7ea0379adccbd8'), ('tata_plus.folha_envio_gerar(text)', '58ff46cc35cf439cd0d0979a21821e2e')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  create temp table folha_antes as
    select tata_plus.folha_premiacao('2027-01') as premiacao, tata_plus.folha_gorjeta('2027-01') as gorjeta, tata_plus.folha_premio_gorjeta('2027-01') as variavel, tata_plus.folha_fechamento('2027-01') as fechamento;
  perform set_config('request.jwt.claims', '', true);
end $$;

-- ───────────────────────── Tabelas ─────────────────────────
-- Os dias da foto guardam de onde veio a ausência e o motivo. Folga, férias e licença continuam na divisão, com pontos.
alter table fechamento_folha.presenca_dia
  add column if not exists motivo text,               -- como aparece na dica do dia
  drop constraint presenca_dia_origem,
  add constraint presenca_dia_origem check (origem in ('ausencias', 'ferias', 'escala', 'cadastro', 'sancoes', 'manual', 'importado')),
  drop constraint presenca_dia_pontos,
  add constraint presenca_dia_pontos check (pontos >= 0 and case when codigo = 'P' then pontos > 0 when codigo in ('FO', 'L') then true else pontos = 0 end);

-- Quem conferiu cada pessoa, e que total viu. Se o total de agora for outro, aparece como "mudou".
create table if not exists fechamento_folha.conferencias (
  competencia     text not null references fechamento_folha.competencias (competencia),
  matricula       text not null,
  total_conferido numeric(14,2) not null,
  atualizado_em   timestamptz,
  atualizado_por  text,
  primary key (competencia, matricula)
);

-- A foto do mês, gravada ao fechar: os dias em presenca_dia; gorjeta, prêmio, banco de horas e bonificação por unidade em resultado_mes; o resto nestas duas.
-- De onde saiu o prêmio de cada pessoa em cada unidade.
create table if not exists fechamento_folha.premio_mes (
  competencia    text not null,
  matricula      text not null,
  unidade        text not null,
  cheio          numeric(14,2) not null,              -- pontos × valor do ponto
  descontos      numeric(14,2) not null,
  bonus          numeric(14,2) not null,
  zerado_por     text,
  metas          jsonb not null,                      -- resultado final de cada meta, automático ou marcado, com valor e detalhe
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, unidade),
  foreign key (competencia, matricula, unidade) references fechamento_folha.resultado_mes (competencia, matricula, unidade)
);
-- Uma linha por pessoa, na unidade em que terminou o mês.
create table if not exists fechamento_folha.pagamento_mes (
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,
  nome           text not null,
  unidade        text not null,
  departamento   text not null,
  cargo          text not null,
  admissao       date not null,
  demissao       date,
  dias           integer not null,
  dias_periodo   integer not null,
  salario        numeric(14,2),                       -- nulo: o cargo não tinha salário
  fixo           numeric(14,2) not null,
  gorjeta        numeric(14,2) not null,
  premio         numeric(14,2) not null,
  extras         numeric(14,2) not null,
  descontos      numeric(14,2) not null,
  adiantamentos  numeric(14,2) not null,
  total          numeric(14,2) not null,
  partes         jsonb not null,                      -- uma entrada por unidade
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula),
  constraint pagamento_mes_dias check (dias between 1 and dias_periodo),
  constraint pagamento_mes_total check (total = fixo + gorjeta + premio + extras - descontos - adiantamentos)
);

-- As mesmas proteções das outras tabelas da Folha: acesso fechado, trava de mês, quem fez e histórico.
do $$
declare v_t text; v_chave text;
begin
  for v_t, v_chave in values ('conferencias', $k$'competencia', 'matricula'$k$), ('premio_mes', $k$'competencia', 'matricula', 'unidade'$k$), ('pagamento_mes', $k$'competencia', 'matricula'$k$) loop
    execute format('alter table fechamento_folha.%I enable row level security', v_t);
    execute format('create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.%I for each row execute function fechamento_folha.travar_mes_fechado()', v_t);
    execute format('create or replace trigger travar_truncate before truncate on fechamento_folha.%I for each statement execute function fechamento_folha.travar_mes_fechado()', v_t);
    execute format('create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.%I for each row execute function registro.carimbar_atualizacao()', v_t);
    execute format('create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.%I for each row execute function registro.registrar_movimentacao(%s)', v_t, v_chave);
    execute format('create or replace trigger registrar_truncate after truncate on fechamento_folha.%I for each statement execute function registro.registrar_truncate()', v_t);
  end loop;
end $$;
revoke all on fechamento_folha.conferencias, fechamento_folha.premio_mes, fechamento_folha.pagamento_mes from public, anon, authenticated;

-- A unidade de cada pessoa também não muda para trás: a lista de transferências do mês fechado sai de lotacoes.
create or replace function fechamento_folha.travar_lotacao_fechada()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_desde date := least(old.desde, new.desde); v_mes text;
begin
  perform 1 from fechamento_folha.competencias c where c.fim >= v_desde for share;   -- espera quem estiver fechando um mês
  select max(c.competencia) into v_mes from fechamento_folha.competencias c where c.fim >= v_desde and c.fechada;
  if v_mes is not null then raise exception 'O mês % está fechado: a unidade de cada pessoa até ele não muda.', v_mes; end if;
  return coalesce(new, old);
end $$;
create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.lotacoes for each row execute function fechamento_folha.travar_lotacao_fechada();
create or replace trigger travar_truncate before truncate on fechamento_folha.lotacoes for each statement execute function fechamento_folha.travar_mes_fechado();

-- ───────────────────────── Quem entra na folha ─────────────────────────
-- Dias de cada pessoa na folha, por trecho da base. Os dias como PJ não contam: quem é PJ no mês inteiro não aparece, e quem mudou no meio fica só com os outros dias.
create or replace function fechamento_folha.dias_folha(p_competencia text, p_matricula text default null)
returns table (matricula text, inicio date, dias integer)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with contrato as (                                  -- o primeiro contrato da pessoa vale desde sempre
    select d.matricula, d.detalhes ->> 'vinculo' as vinculo, coalesce(d.fim, 'infinity') as fim,
           case when row_number() over (partition by d.matricula order by d.inicio) = 1 then '-infinity' else d.inicio end as inicio
      from dp_rh.colaborador_direitos d where d.direito = 'contrato' and (p_matricula is null or d.matricula = p_matricula)
  ),
  trecho as (
    select b.matricula, b.inicio, b.fim - b.inicio + 1 - coalesce((select sum(least(b.fim, k.fim) - greatest(b.inicio, k.inicio) + 1) from contrato k
                                                                    where k.matricula = b.matricula and k.vinculo = 'PJ' and k.inicio <= b.fim and k.fim >= b.inicio), 0) as dias
      from fechamento_folha.pessoa_mes b where b.competencia = p_competencia and (p_matricula is null or b.matricula = p_matricula)
  )
  select t.matricula, t.inicio, t.dias::integer from trecho t where t.dias > 0;
$$;

-- Quem está fora da folha não recebe lançamento, correção nem admissão. O que já existia pode ser excluído.
create or replace function fechamento_folha.travar_fora_da_folha()
returns trigger
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
begin
  if not exists (select 1 from fechamento_folha.dias_folha(new.competencia, new.matricula)) then
    raise exception '% não está no Fechamento deste mês: quem é PJ fica fora.', coalesce((select btrim(p.nome) from tata_plus.profiles p where p.matricula = new.matricula), 'Esta pessoa');
  end if;
  return new;
end $$;
create or replace trigger travar_fora_da_folha before insert on fechamento_folha.lancamentos for each row execute function fechamento_folha.travar_fora_da_folha();
create or replace trigger travar_fora_da_folha before insert on fechamento_folha.correcoes for each row execute function fechamento_folha.travar_fora_da_folha();
create or replace trigger travar_fora_da_folha before insert on fechamento_folha.admissao_descontos for each row execute function fechamento_folha.travar_fora_da_folha();

-- ───────────────────────── Contas ─────────────────────────

-- A de antes. No mês gravado, só quem está na divisão da gorjeta, com a origem e o motivo de cada dia.
create or replace function fechamento_folha.apuracao(p_competencia text)
returns table (matricula text, unidade text, data date, codigo text, pontos numeric, origem text, motivo text)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.inicio, c.fim, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  dias as (
    select d::date as data from mes cross join lateral generate_series(mes.inicio, mes.fim, interval '1 day') d
  ),
  equipe as (
    select e.* from fechamento_folha.equipe_gorjeta(p_competencia) e where e.pontos > 0
  ),
  grade as (
    select g.matricula, g.unidade, d.data, e.pontos,
           case when e.matricula is null then case when d.data < g.admissao then 'ADM' when d.data > g.demissao then 'DEM' else 'TRO' end end as fora
      from (select distinct x.matricula, x.unidade, x.admissao, x.demissao from equipe x) g
      cross join dias d
      left join equipe e on e.matricula = g.matricula and e.unidade = g.unidade and d.data between e.inicio and e.fim
  ),
  cadastro as (
    select distinct on (z.matricula, z.data) z.matricula, z.data, z.codigo, z.origem, z.motivo
      from (select a.matricula, a.data_falta as data, 1 as ordem, 'ausencias' as origem,
                   coalesce(fechamento_folha.codigo_ausencia(a.devolutiva), fechamento_folha.codigo_ausencia(a.tipo)) as codigo,
                   regexp_replace(btrim(case when fechamento_folha.codigo_ausencia(a.devolutiva) is not null then a.devolutiva else a.tipo end), '^(.* )?foi ', '') as motivo
              from dp_rh.ausencias a join mes on a.data_falta between mes.inicio and mes.fim
             where not coalesce(a.excluido, false)
            union all
            select f.matricula, d.data, 2, 'ferias', 'FO', 'Férias'
              from dp_rh.ferias f
              cross join lateral (values (f.ini1, f.fim1), (f.ini2, f.fim2), (f.ini3, f.fim3)) v(ini, fim)
              join dias d on d.data between v.ini and v.fim
             where f.aprovado = 'Sim'
            union all
            select s.matricula, s.data, 3, 'escala', 'FO', coalesce(nullif(btrim(s.folga_tipo), ''), 'Folga')
              from dp_rh.escala_dias s join mes on s.data between mes.inicio and mes.fim
             where s.folga and s.folga_tipo is distinct from 'Curso') z
     where z.codigo is not null
     order by z.matricula, z.data, z.ordem
  )
  select r.matricula, r.unidade, d.data, coalesce(p.codigo, 'P'), coalesce(p.pontos, r.ponto_gorjeta), nullif(p.origem, 'cadastro'), p.motivo
    from mes
    join fechamento_folha.resultado_mes r on mes.gravado and r.competencia = p_competencia and (r.ponto_gorjeta > 0 or r.ponto_premio is null)
    cross join dias d
    left join fechamento_folha.presenca_dia p on p.data = d.data and p.matricula = r.matricula and p.unidade = r.unidade
  union all
  select g.matricula, g.unidade, g.data, v.codigo,
         case when g.fora is null and fechamento_folha.fica_na_divisao(v.codigo, v.motivo) then g.pontos else 0 end,
         v.origem, v.motivo
    from mes
    join grade g on not mes.gravado
    left join fechamento_folha.presenca_dia m on m.data = g.data and m.matricula = g.matricula and m.unidade = g.unidade and m.origem = 'manual'
    left join cadastro c on c.matricula = g.matricula and c.data = g.data
    cross join lateral (select coalesce(g.fora, m.codigo, c.codigo, 'P') as codigo,
                               case when g.fora is not null then null when m.codigo is not null then 'manual' when c.codigo <> 'P' then c.origem end as origem,
                               case when g.fora is null and m.codigo is null and c.codigo <> 'P' then c.motivo end as motivo) v;
$$;

-- A de antes. Mês gravado: sai da foto.
create or replace function fechamento_folha.premio_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, pontos numeric, admissao date, demissao date, dias integer, dias_periodo integer,
               cheio numeric, descontos numeric, bonus numeric, premio numeric, zerado_por text, falta_apurar boolean, metas jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.competencia, c.inicio, c.fim, a.inicio as antes_inicio, a.fim as antes_fim, exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c
      left join fechamento_folha.competencias a on a.fim = c.inicio - 1
     where c.competencia = p_competencia
  ),
  aus as materialized (select x.* from mes cross join lateral fechamento_folha.ausencias_mes(mes.competencia) x where not mes.gravado),
  equipe as materialized (select x.* from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where not mes.gravado and x.ponto_premio > 0),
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
  base as (
    select distinct on (e.matricula, e.unidade) e.matricula, e.nome, e.unidade, e.departamento, e.cargo, e.ponto_premio as pontos, e.admissao, e.demissao,
           d.dias, d.dias_periodo,
           round(e.ponto_premio * coalesce(r.valor_ponto, 0), 2) as cheio, r.faltas_zera, r.atestados_desconta, r.atestados_zera,
           case when e.demissao between mes.inicio and mes.fim then 'Demissão em ' || to_char(e.demissao, 'DD/MM/YYYY') end as saiu
      from equipe e
      cross join mes
      join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = e.matricula and d.unidade = e.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = e.unidade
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
    cross join lateral (select coalesce(t.descontos, 0) as descontos, coalesce(t.bonus, 0) as bonus, coalesce(b.saiu, t.zerado) as zerado) v
  union all
  select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_premio, r.admissao, r.demissao, r.dias, r.dias_periodo, f.cheio, f.descontos, f.bonus, r.premio, f.zerado_por, false, f.metas
    from fechamento_folha.premio_mes f
    join fechamento_folha.resultado_mes r on r.competencia = f.competencia and r.matricula = f.matricula and r.unidade = f.unidade
   where f.competencia = p_competencia;
$$;

-- A de antes, sem os dias como PJ. Mês gravado: sai da foto.
create or replace function fechamento_folha.pagamento_pessoa(p_competencia text)
returns table (matricula text, nome text, unidade text, departamento text, cargo text, admissao date, demissao date, dias integer, dias_periodo integer, salario numeric,
               fixo numeric, gorjeta numeric, premio numeric, extras numeric, descontos numeric, adiantamentos numeric, total numeric, partes jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (
    select c.competencia, c.fim - c.inicio + 1 as dias, exists (select 1 from fechamento_folha.pagamento_mes f where f.competencia = c.competencia) as gravado
      from fechamento_folha.competencias c where c.competencia = p_competencia
  ),
  base as materialized (select x.* from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where not mes.gravado),
  equipe as materialized (select e.*, f.dias from base e join fechamento_folha.dias_folha(p_competencia) f on f.matricula = e.matricula and f.inicio = e.inicio),
  pessoa as (
    select distinct on (e.matricula) e.*, sum(e.dias) over (partition by e.matricula) as na_empresa, sum(e.salario * e.dias) over (partition by e.matricula) as fixo
      from equipe e order by e.matricula, e.inicio desc
  ),
  parte as (
    select q.matricula, coalesce(sum(g.gorjeta), 0) as gorjeta, coalesce(sum(p.premio), 0) as premio,
           jsonb_agg(jsonb_build_object('unidade', q.unidade, 'dias', d.dias, 'presentes', coalesce(a.dias, 0), 'pontos_gorjeta', case when q.unidade in ('Itaim', 'Pinheiros') then q.ponto_gorjeta else 0 end,
                                        'gorjeta', coalesce(g.gorjeta, 0), 'pontos_premio', q.ponto_premio, 'valor_ponto', r.valor_ponto, 'premio_descontos', coalesce(p.descontos, 0),
                                        'premio_bonus', coalesce(p.bonus, 0), 'zerado_por', p.zerado_por, 'falta_apurar', coalesce(p.falta_apurar, false), 'premio', coalesce(p.premio, 0)) order by q.inicio) as partes
      from (select distinct on (e.matricula, e.unidade) e.* from equipe e order by e.matricula, e.unidade, e.inicio desc) q
      left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade
      left join fechamento_folha.gorjeta_pessoa(p_competencia) g on g.matricula = q.matricula and g.unidade = q.unidade
      left join fechamento_folha.premio_pessoa(p_competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
      left join (select x.matricula, x.unidade, count(*) as dias from fechamento_folha.apuracao(p_competencia) x where x.pontos > 0 group by x.matricula, x.unidade) a on a.matricula = q.matricula and a.unidade = q.unidade
      left join fechamento_folha.premio_regras r on r.competencia = p_competencia and r.unidade = q.unidade
     group by q.matricula
  ),
  lancado as (
    select l.matricula, sum(l.valor) filter (where l.grupo = 'extras') as extras, sum(l.valor) filter (where l.grupo = 'descontos') as descontos, sum(l.valor) filter (where l.grupo = 'adiantamentos') as adiantamentos
      from fechamento_folha.lancamentos_mes(p_competencia) l group by l.matricula
  )
  select p.matricula, p.nome, p.unidade, p.departamento, p.cargo, p.admissao, p.demissao, p.na_empresa::integer, mes.dias, round(p.salario, 2),
         v.fixo, q.gorjeta, q.premio, v.extras, v.descontos, v.adiantamentos, v.fixo + q.gorjeta + q.premio + v.extras - v.descontos - v.adiantamentos, q.partes
    from pessoa p
    cross join mes
    join parte q on q.matricula = p.matricula
    left join lancado l on l.matricula = p.matricula
    cross join lateral (select round(coalesce(p.fixo, 0) / mes.dias, 2) as fixo, coalesce(l.extras, 0) as extras, coalesce(l.descontos, 0) as descontos, coalesce(l.adiantamentos, 0) as adiantamentos) v
  union all
  select f.matricula, f.nome, f.unidade, f.departamento, f.cargo, f.admissao, f.demissao, f.dias, f.dias_periodo, f.salario, f.fixo, f.gorjeta, f.premio, f.extras, f.descontos, f.adiantamentos, f.total, f.partes
    from fechamento_folha.pagamento_mes f where f.competencia = p_competencia;
$$;

-- A de antes, sem admissão nem prêmio de quem está fora da folha. Mês fechado: o nome é o da foto.
create or replace function fechamento_folha.itens_mes(p_competencia text, p_valores boolean)
returns table (matricula text, envio integer, item jsonb)
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with mes as (select c.* from fechamento_folha.competencias c where c.competencia = p_competencia),
  folha as materialized (select distinct f.matricula from fechamento_folha.dias_folha(p_competencia) f),
  entrou as materialized (select distinct x.matricula from mes cross join lateral fechamento_folha.equipe_mes(mes.competencia) x where x.admissao between mes.inicio and mes.fim),
  premio as materialized (                            -- só depois do primeiro envio com a Premiação concluída
    select x.matricula, sum(x.premio) as valor from mes cross join lateral fechamento_folha.premio_pessoa(mes.competencia) x
     where exists (select 1 from fechamento_folha.premio_enviado y where y.competencia = mes.competencia) group by x.matricula
  ),
  recado as (
    select l.matricula, l.envio, l.texto as enviado,
           case when l.em_horas then 'Pagamento banco de horas 50% ' || fechamento_folha.horas(l.minutos) else l.nome || ' ' || fechamento_folha.reais(l.valor, p_valores) end || coalesce(' (' || l.obs || ')', '') as texto,
           jsonb_build_object('origem', 'lancamento', 'aba', 'Lançamentos', 'id', l.id, 'tipo', l.tipo_id, 'nome', l.nome, 'sentido', l.sentido, 'minutos', l.minutos, 'horas_mes', l.horas_mes, 'valor', case when p_valores then l.valor end, 'obs', l.obs) as item
      from fechamento_folha.lancamentos_mes(p_competencia) l
    union all
    select c.matricula, c.envio, c.texto,
           case c.campo when 'outro' then c.obs
                        when 'vt'    then c.para || ' vale-transporte (6%)' || coalesce(' (' || c.obs || ')', '')
                        else 'Corrigir ' || lower(k.nome) || coalesce(': ' || v.de, '') || ' para ' || v.para || coalesce(' (' || c.obs || ')', '') end,
           jsonb_build_object('origem', 'correcao', 'aba', 'Lançamentos', 'id', c.id, 'campo', c.campo, 'nome', k.nome, 'de', case when p_valores or c.campo <> 'salario' then c.de end,
                              'para', case when p_valores or c.campo <> 'salario' then c.para end, 'obs', c.obs)
      from fechamento_folha.correcoes c
      join (values ('cargo', 'Cargo'), ('unidade', 'Unidade'), ('depto', 'Departamento'), ('cc', 'Centro de custo'), ('salario', 'Salário'), ('vt', 'Vale-transporte'), ('outro', 'Outro recado')) k(campo, nome) on k.campo = c.campo
      cross join lateral (select case c.campo when 'salario' then fechamento_folha.reais(c.de::numeric, p_valores) else c.de end as de,
                                 case c.campo when 'salario' then fechamento_folha.reais(c.para::numeric, p_valores) else c.para end as para) v
     where c.competencia = p_competencia
    union all
    select a.matricula, a.envio, a.texto,
           coalesce(nullif(concat_ws(' - ', case when a.assistencial then 'Contribuição assistencial' end, case when a.vale_refeicao then 'Vale-refeição (1%)' end, case when a.vale_transporte then 'Vale-transporte (6%)' end), ''), 'Sem descontos'),
           jsonb_build_object('origem', 'admissao', 'aba', 'Admissões', 'nome', 'Admissão', 'assistencial', a.assistencial, 'vale_refeicao', a.vale_refeicao, 'vale_transporte', a.vale_transporte)
      from (select coalesce(d.matricula, e.matricula) as matricula, d.envio, d.texto, coalesce(d.assistencial, true) as assistencial, coalesce(d.vale_refeicao, true) as vale_refeicao,
                   coalesce(d.vale_transporte, true) as vale_transporte, e.matricula is not null as entrou
              from (select x.matricula from entrou x join folha f on f.matricula = x.matricula) e
              full join (select x.* from fechamento_folha.admissao_descontos x where x.competencia = p_competencia) d on d.matricula = e.matricula) a
     where a.entrou or a.envio is not null
    union all
    select q.matricula, q.envio, q.texto, 'Alterar valor de premiação para ' || fechamento_folha.reais(q.valor, p_valores),
           jsonb_build_object('origem', 'premio', 'aba', 'Lançamentos', 'nome', 'Premiação alterada', 'valor', case when p_valores then q.valor end)
      from (select x.matricula, x.envio, x.texto, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia and x.texto is not null
            union all                                 -- o que a contabilidade tem contra a conta de agora
            select coalesce(a.matricula, b.matricula), null, null, coalesce(b.valor, 0)
              from (select distinct on (x.matricula) x.matricula, x.valor from fechamento_folha.premio_enviado x where x.competencia = p_competencia order by x.matricula, x.envio desc) a
              full join (select x.* from premio x join folha f on f.matricula = x.matricula) b on b.matricula = a.matricula
             where coalesce(a.valor, 0) <> coalesce(b.valor, 0)) q
  )
  select r.matricula, r.envio, r.item || jsonb_build_object('matricula', r.matricula, 'colaborador', coalesce(f.nome, btrim(p.nome)), 'envio', r.envio, 'texto', case when p_valores then coalesce(r.enviado, r.texto) else r.texto end)
    from recado r
    join mes on r.envio is not null or not mes.fechada
    left join tata_plus.profiles p on p.matricula = r.matricula
    left join fechamento_folha.pagamento_mes f on f.competencia = p_competencia and f.matricula = r.matricula;
$$;

-- A de antes. Dá para excluir também o de quem saiu da base do mês: sem isso, o mês não fecha.
create or replace function fechamento_folha.excluir_item(p_origem text, p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_mes text; v_quem text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::excluir-lancamento') is not true then
    raise exception 'Você não tem permissão para excluir.' using errcode = '42501';
  end if;
  select x.competencia, x.matricula into v_mes, v_quem
    from (select 'lancamento' as origem, l.id, l.competencia, l.matricula from fechamento_folha.lancamentos l union all select 'correcao', c.id, c.competencia, c.matricula from fechamento_folha.correcoes c) x
   where x.origem = p_origem and x.id = p_id;
  if not found then raise exception 'Este lançamento não existe mais. Atualize a página.'; end if;
  perform fechamento_folha.exigir_etapa_aberta(v_mes, 'lancamentos');
  if (dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) or v_quem = any(tata_plus.minha_subarvore())) is not true then
    raise exception 'Esta pessoa não é da sua equipe.' using errcode = '42501';
  end if;
  if p_origem = 'lancamento' then delete from fechamento_folha.lancamentos l where l.id = p_id; else delete from fechamento_folha.correcoes c where c.id = p_id; end if;
  return jsonb_build_object('ok', true);
end $$;

-- A de antes. Mudança que chega depois de o mês fechar vale a partir do primeiro dia aberto: a unidade e as transferências do mês fechado não mudam.
create or replace function fechamento_folha.atualizar_lotacoes()
returns integer
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_n integer;
begin
  insert into fechamento_folha.lotacoes (matricula, desde, unidade, departamento)
  select p.matricula, greatest(coalesce(l.desde, p.data_admissao), u.desde, (select max(c.fim) + 1 from fechamento_folha.competencias c where c.fechada)), fechamento_folha.unidade_padrao(p.unidade), p.departamento
    from tata_plus.profiles p
    left join tata_plus.colaborador_lotacao l on l.matricula = p.matricula
    left join lateral (select x.* from fechamento_folha.lotacoes x
                        where x.matricula = p.matricula order by x.desde desc limit 1) u on true
   where p.data_admissao is not null
     and fechamento_folha.unidade_padrao(p.unidade) is not null
     and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= '2026-11-16'))   -- quem saiu antes não entra em nenhuma base
     and (u.matricula is null
          or (u.unidade, u.departamento) is distinct from (fechamento_folha.unidade_padrao(p.unidade), p.departamento))
  on conflict (matricula, desde) do update set unidade = excluded.unidade, departamento = excluded.departamento;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- A de antes. Quem sai de uma unidade e volta para ela no mesmo mês fica com um só departamento, cargo e pontos nela: os que o mês já guardou ou, se ainda não guardou, os da volta. A foto tem uma linha por pessoa e unidade.
create or replace function fechamento_folha.montar_base(p_competencia text)
returns integer
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v_ini date; v_fim date; v_n integer;
begin
  if not fechamento_folha.competencia_aberta(p_competencia) then
    raise exception 'O mês % está fechado ou não existe.', p_competencia;
  end if;
  select c.inicio, c.fim into v_ini, v_fim from fechamento_folha.competencias c where c.competencia = p_competencia;

  with gente as (                                     -- quem trabalhou no período, com a entrada e a saída dentro dele
    select p.matricula, p.cargo, greatest(v_ini, p.data_admissao) as ini,
           least(v_fim, case when p.status = 'Inativo' then p.data_demissao end) as fim
      from tata_plus.profiles p
     where p.data_admissao <= v_fim
       and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= greatest(v_ini, p.data_admissao)))
  ),
  linha as (                                          -- a primeira linha de cada pessoa vale desde sempre
    select l.matricula, l.unidade, l.departamento, lag(l.unidade) over w as antes,
           case when row_number() over w = 1 then '-infinity'::date else l.desde end as de
      from fechamento_folha.lotacoes l
    window w as (partition by l.matricula order by l.desde)
  ),
  trecho as (                                         -- um trecho por unidade, até a troca seguinte
    select n.matricula, n.unidade, n.de,
           coalesce(lead(n.de) over (partition by n.matricula order by n.de) - 1, 'infinity'::date) as ate
      from linha n
     where n.antes is distinct from n.unidade
  ),
  tabela as (
    select distinct on (fechamento_folha.chave_cargo(k.cargo_id)) fechamento_folha.chave_cargo(k.cargo_id) as chave,
           k.cargo_id, k.ponto_gorjeta, k.ponto_premio, k.salario_fixo
      from dp_rh.cargos k
     order by 1, k.cargo_id
  ),
  gravado as (                                        -- o que o mês já guardou da pessoa naquela unidade: os pontos são de cada unidade
    select distinct on (b.matricula, b.unidade) b.*
      from fechamento_folha.pessoa_mes b
     where b.competencia = p_competencia and b.cargo_id is not null
     order by b.matricula, b.unidade, b.inicio
  ),
  alvo as materialized (
    select g.matricula, greatest(g.ini, t.de) as inicio, least(g.fim, t.ate) as fim, t.unidade,
           coalesce(m.departamento, d.departamento)   as departamento,
           coalesce(m.cargo, g.cargo)                 as cargo,
           coalesce(m.cargo_id, k.cargo_id)           as cargo_id,
           coalesce(m.ponto_gorjeta, k.ponto_gorjeta) as ponto_gorjeta,
           coalesce(m.ponto_premio, k.ponto_premio)   as ponto_premio,
           coalesce(m.salario_fixo, k.salario_fixo)   as salario_fixo
      from gente g
      join trecho t on t.matricula = g.matricula and t.de <= g.fim and t.ate >= g.ini
      left join lateral (select n.departamento from linha n
                          where n.matricula = g.matricula and n.unidade = t.unidade and n.de <= g.fim order by n.de desc limit 1) d on true
      left join gravado m on m.matricula = g.matricula and m.unidade = t.unidade
      left join tabela k on k.chave = fechamento_folha.chave_cargo(coalesce(m.cargo_id, g.cargo || '-' || d.departamento || '-' || t.unidade))
  ),
  sai as (                                            -- desligado ainda sem data no cadastro continua na base até a data chegar
    delete from fechamento_folha.pessoa_mes b
     using tata_plus.profiles p
     where b.competencia = p_competencia and p.matricula = b.matricula
       and (p.status = 'Ativo' or (p.status = 'Inativo' and p.data_demissao >= p.data_admissao))
       and not exists (select 1 from alvo a where a.matricula = b.matricula and a.inicio = b.inicio)
    returning 1
  ),
  muda as (
    update fechamento_folha.pessoa_mes b
       set fim = a.fim, unidade = a.unidade, departamento = a.departamento, cargo = a.cargo, cargo_id = a.cargo_id,
           ponto_gorjeta = a.ponto_gorjeta, ponto_premio = a.ponto_premio, salario_fixo = a.salario_fixo
      from alvo a
     where b.competencia = p_competencia and b.matricula = a.matricula and b.inicio = a.inicio
       and (b.fim, b.unidade, b.departamento, b.cargo, b.cargo_id, b.ponto_gorjeta, b.ponto_premio, b.salario_fixo)
           is distinct from (a.fim, a.unidade, a.departamento, a.cargo, a.cargo_id, a.ponto_gorjeta, a.ponto_premio, a.salario_fixo)
    returning 1
  ),
  entra as (
    insert into fechamento_folha.pessoa_mes
      (competencia, matricula, inicio, fim, unidade, departamento, cargo, cargo_id, ponto_gorjeta, ponto_premio, salario_fixo)
    select p_competencia, a.matricula, a.inicio, a.fim, a.unidade, a.departamento, a.cargo, a.cargo_id,
           a.ponto_gorjeta, a.ponto_premio, a.salario_fixo
      from alvo a
     where not exists (select 1 from fechamento_folha.pessoa_mes b
                        where b.competencia = p_competencia and b.matricula = a.matricula and b.inicio = a.inicio)
    returning 1
  )
  select (select count(*) from sai) + (select count(*) from muda) + (select count(*) from entra) into v_n;
  return v_n;
end $$;

-- Tudo o que as abas mostram do mês, pessoa por pessoa. É lido antes e depois de gravar a foto: tem de sair igual.
create or replace function fechamento_folha.retrato(p_competencia text)
returns jsonb
language sql
stable
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
  with ap as materialized (select * from fechamento_folha.apuracao(p_competencia))
  select jsonb_build_object(
    'presenca',  (select coalesce(jsonb_agg(to_jsonb(a) order by a.matricula, a.unidade, a.data), '[]') from ap a where a.codigo <> 'P' or a.origem is not null),
    'pontos',    (select coalesce(jsonb_agg(to_jsonb(a) order by a.matricula, a.unidade), '[]') from (select x.matricula, x.unidade, sum(x.pontos) as pontos from ap x group by x.matricula, x.unidade) a),
    'gorjeta',   (select coalesce(jsonb_agg(to_jsonb(g) order by g.matricula, g.unidade), '[]') from fechamento_folha.gorjeta_pessoa(p_competencia) g),
    'premio',    (select coalesce(jsonb_agg(to_jsonb(p) order by p.matricula, p.unidade), '[]') from fechamento_folha.premio_pessoa(p_competencia) p),
    'variavel',  (select coalesce(jsonb_agg(to_jsonb(v) order by v.matricula, v.unidade), '[]') from fechamento_folha.variavel_pessoa(p_competencia) v),
    'pagamento', (select coalesce(jsonb_agg(to_jsonb(p) order by p.matricula), '[]') from fechamento_folha.pagamento_pessoa(p_competencia) p),
    'itens',     (select coalesce(jsonb_agg(i.item order by i.matricula, i.item ->> 'origem', i.item ->> 'id', i.envio), '[]') from fechamento_folha.itens_mes(p_competencia, true) i));
$$;

-- Grava a foto e devolve o que foi gravado. Lê tudo de uma vez, antes de gravar: com resultado_mes preenchido, as contas passam a ler a foto.
create or replace function fechamento_folha.gravar_foto(p_competencia text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'pg_temp'
as $$
declare v jsonb; v_depois jsonb; v_pontos jsonb; v_quem text; v_coluna text;
begin
  select fechamento_folha.retrato(p_competencia),
         (select coalesce(jsonb_object_agg(e.matricula || '|' || e.unidade, e.pontos), '{}')
            from (select distinct on (x.matricula, x.unidade) x.* from fechamento_folha.equipe_gorjeta(p_competencia) x order by x.matricula, x.unidade, x.inicio desc) e)
    into v, v_pontos;

  select string_agg(distinct x.nome, ', ') into v_quem
    from jsonb_to_recordset((v -> 'variavel') || (v -> 'pagamento')) x(nome text, cargo text, departamento text, admissao date, demissao date)
   where coalesce(btrim(x.cargo), '') = '' or coalesce(btrim(x.departamento), '') = '' or x.admissao is null or x.demissao < x.admissao;
  if v_quem is not null then raise exception 'Acerte no cadastro o cargo, o departamento ou as datas de: %.', v_quem; end if;

  insert into fechamento_folha.presenca_dia as q (data, matricula, unidade, codigo, pontos, origem, motivo)
  select x.data, x.matricula, x.unidade, x.codigo, x.pontos, coalesce(x.origem, 'cadastro'), x.motivo
    from jsonb_to_recordset(v -> 'presenca') x(data date, matricula text, unidade text, codigo text, pontos numeric, origem text, motivo text)
  on conflict (data, matricula, unidade) do update set codigo = excluded.codigo, pontos = excluded.pontos, origem = excluded.origem, motivo = excluded.motivo;

  insert into fechamento_folha.resultado_mes (competencia, matricula, unidade, nome, departamento, cargo, ponto_gorjeta, gorjeta, admissao, demissao, origem, ponto_premio, dias, dias_periodo, premio, banco_horas, bonificacao)
  select p_competencia, x.matricula, x.unidade, x.nome, x.departamento, x.cargo, coalesce((v_pontos ->> (x.matricula || '|' || x.unidade))::numeric, 0), x.gorjeta, x.admissao, x.demissao, 'calculado',
         x.pontos, x.dias, x.dias_periodo, x.premio, x.banco_horas, x.bonificacao
    from jsonb_to_recordset(v -> 'variavel') x(matricula text, unidade text, nome text, departamento text, cargo text, gorjeta numeric, admissao date, demissao date, pontos numeric, dias integer, dias_periodo integer,
                                               premio numeric, banco_horas numeric, bonificacao numeric);

  insert into fechamento_folha.premio_mes (competencia, matricula, unidade, cheio, descontos, bonus, zerado_por, metas)
  select p_competencia, x.matricula, x.unidade, x.cheio, x.descontos, x.bonus, x.zerado_por, x.metas from jsonb_populate_recordset(null::fechamento_folha.premio_mes, v -> 'premio') x;

  insert into fechamento_folha.pagamento_mes (competencia, matricula, nome, unidade, departamento, cargo, admissao, demissao, dias, dias_periodo, salario, fixo, gorjeta, premio, extras, descontos, adiantamentos, total, partes)
  select p_competencia, x.matricula, x.nome, x.unidade, x.departamento, x.cargo, x.admissao, x.demissao, x.dias, x.dias_periodo, x.salario, x.fixo, x.gorjeta, x.premio, x.extras, x.descontos, x.adiantamentos, x.total, x.partes
    from jsonb_populate_recordset(null::fechamento_folha.pagamento_mes, v -> 'pagamento') x;

  v_depois := fechamento_folha.retrato(p_competencia);
  if v_depois is distinct from v then
    with antes as (select k.key, i from jsonb_each(v) k cross join lateral jsonb_array_elements(k.value) i),
         depois as (select k.key, i from jsonb_each(v_depois) k cross join lateral jsonb_array_elements(k.value) i)
    select string_agg(distinct coalesce(btrim(p.nome), x.i ->> 'matricula'), ', ') into v_quem
      from ((select * from antes except select * from depois) union (select * from depois except select * from antes)) x
      left join tata_plus.profiles p on p.matricula = x.i ->> 'matricula';
    raise exception 'A foto do mês não ficou igual à tela. Nada foi gravado.%', coalesce(' Confira o cadastro de: ' || v_quem || '.', '');
  end if;
  return v;
exception when integrity_constraint_violation then   -- a regra de uma das tabelas da foto recusou
  get stacked diagnostics v_quem = constraint_name, v_coluna = column_name;
  raise exception 'Não deu para guardar a foto do mês (%). Nada foi gravado: avise quem cuida do banco de dados.', coalesce(nullif(v_quem, ''), v_coluna);
end $$;

-- ───────────────────────── Páginas ─────────────────────────
-- A de antes, com quem pode conferir, concluir etapa e fechar, e a situação da conferência de cada pessoa. No mês fechado, nada sai do cadastro.
create or replace function tata_plus.folha_fechamento(p_competencia text default null)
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
  if p_competencia < '2027-01' then raise exception 'Lançamentos e Fechamento começam em janeiro de 2027.'; end if;
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;

  return (
    with gente as materialized (select * from fechamento_folha.pagamento_pessoa(c.competencia) p where v_todas or p.matricula = any(v_sub)),
    banco as materialized (select * from fechamento_folha.banco_horas_mes(c.competencia) where not c.fechada)
    select jsonb_build_object(
      'competencia', c.competencia, 've_valores', v_valor,
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'enviar',   not c.fechada and v_todas and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::exportar-csv'), false),
      'conferir', not c.fechada and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::conferir-fechamento'), false),
      'concluir', not c.fechada and v_todas and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::concluir-etapa'), false),
      'fechar',   not c.fechada and v_todas and v_valor and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::fechar-mes'), false),
      'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
                  from fechamento_folha.competencias k where k.competencia >= '2027-01'),
      'etapas', (select jsonb_agg(to_jsonb(s) order by array_position(array['gorjeta', 'premiacao', 'lancamentos'], s.etapa)) from fechamento_folha.situacao_etapas(c.competencia) s),
      'tipos', (select jsonb_agg(jsonb_build_object('id', t.id, 'nome', t.nome, 'sentido', t.sentido, 'em_horas', t.em_horas) order by t.ordem) from fechamento_folha.lancamento_tipos t where t.ativo),
      'envios', (select coalesce(jsonb_agg(jsonb_build_object('numero', e.numero, 'enviado_em', (e.atualizado_em at time zone 'America/Sao_Paulo')::date) order by e.numero), '[]')
                   from fechamento_folha.envios e where e.competencia = c.competencia),
      'pessoas', (select coalesce(jsonb_agg(to_jsonb(g) || jsonb_build_object('saldo_minutos', greatest(0, b.saldo - b.pagar), 'horas_mes', b.horas_mes, 'valor_hora', b.valor_hora,
                                                       'conferencia', case when k.total_conferido is null then 'pendente' when k.total_conferido = g.total then 'conferido' else 'mudou' end)
                          || case when v_valor then '{}' else jsonb_build_object('valor_hora', null, 'salario', null, 'fixo', null, 'gorjeta', null, 'premio', null, 'extras', null, 'descontos', null, 'adiantamentos', null, 'total', null,
                           'partes', (select jsonb_agg(x || '{"gorjeta": null, "premio": null, "valor_ponto": null, "premio_descontos": null, "premio_bonus": null}' order by n) from jsonb_array_elements(g.partes) with ordinality k(x, n))) end
                         order by g.nome, g.matricula), '[]')
                    from gente g
                    left join banco b on b.matricula = g.matricula   -- saldo_minutos: o que ainda dá para lançar
                    left join fechamento_folha.conferencias k on k.competencia = c.competencia and k.matricula = g.matricula),
      -- primeiro o que falta enviar
      'itens', (select coalesce(jsonb_agg(i.item order by coalesce(i.envio, 0), i.item ->> 'aba', i.item ->> 'colaborador', i.matricula, i.item ->> 'origem', (i.item ->> 'id')::bigint), '[]')
                  from fechamento_folha.itens_mes(c.competencia, v_valor) i where v_todas or i.matricula = any(v_sub)),
      'historico', (select coalesce(jsonb_agg(jsonb_build_object('competencia', h.competencia, 'unidade', h.unidade, 'departamento', h.departamento, 'total', case when v_valor then h.total end) order by h.competencia, h.unidade, h.departamento), '[]')
                      from (select c.competencia, g.unidade, g.departamento, sum(g.total) as total from gente g group by g.unidade, g.departamento
                            union all
                            select k.competencia, p.unidade, p.departamento, sum(p.total) from fechamento_folha.competencias k cross join lateral fechamento_folha.pagamento_pessoa(k.competencia) p
                             where k.competencia >= '2027-01' and k.competencia <> c.competencia and (v_todas or p.matricula = any(v_sub)) group by k.competencia, p.unidade, p.departamento) h),
      'pendencias', (select coalesce(jsonb_agg(jsonb_build_object('tipo', x.tipo, 'unidade', g.unidade, 'nome', g.nome, 'texto', x.texto) order by x.tipo, g.nome), '[]')
                       from gente g join banco b on b.matricula = g.matricula
                       cross join lateral (values
                         (coalesce(g.salario, 0) = 0, 'Sem salário', 'O cargo ' || coalesce(g.cargo, '(vazio)') || ', em ' || coalesce(g.departamento, '(vazio)') || ', está sem salário em Cargos e Salários. Até lá, o fixo sai zero e não dá para pagar banco de horas.'),
                         (b.pagar > b.saldo, 'Banco de horas', case when b.demissao is null then 'Tem ' || fechamento_folha.horas(b.pagar) || ' a pagar, e o saldo caiu para ' || fechamento_folha.horas(b.saldo) || '. Mude em Prêmio + Gorjeta antes de gerar o arquivo.'
                            else 'Saiu em ' || to_char(b.demissao, 'DD/MM/YYYY') || ' e tem ' || fechamento_folha.horas(b.pagar) || ' a pagar. O saldo é pago na rescisão: exclua o lançamento.' end)) x(vale, tipo, texto)
                      where x.vale)));
end $$;

-- A de antes. No mês fechado não há o que acertar no cadastro.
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
                    'metas', (select coalesce(jsonb_agg(x || '{"valor": null}' order by n), '[]') from jsonb_array_elements(g.metas) with ordinality k(x, n))) end order by g.nome, g.unidade, g.matricula), '[]')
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
                     from fechamento_folha.pendencias_premio(c.competencia, case when not v_todas then v_sub end) p where not c.fechada));
end $$;

-- A de antes, com as pessoas sempre na mesma ordem: a tela mostra os departamentos na ordem em que chegam. O mês que fechou aqui continua como calculado; só o importado da planilha não é.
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
                                  (select max(m.competencia) from fechamento_folha.competencias m));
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
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia) from fechamento_folha.competencias k),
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

-- A de antes, sem quem está fora da folha: não leva o prêmio de PJ e não envia recado de quem não está no Fechamento.
create or replace function tata_plus.folha_envio_gerar(p_competencia text)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_fechada boolean; v_num integer; v_itens jsonb; v_premios jsonb; v_quem text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::exportar-csv') is not true then
    raise exception 'Você não tem permissão para gerar o arquivo.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then   -- o arquivo leva os valores
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) is not true then
    raise exception 'O arquivo leva todas as unidades: só o RH pode gerar.' using errcode = '42501';
  end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para enviar de janeiro de 2027 em diante.'; end if;
  select c.fechada into v_fechada from fechamento_folha.competencias c where c.competencia = p_competencia for update;   -- ninguém lança enquanto o arquivo é gerado
  if v_fechada is not false then raise exception 'Este mês está fechado ou ainda não começou.'; end if;

  -- o que foi enviado não volta: nada de horas acima do saldo nem de quem já saiu
  select string_agg(b.nome || case when b.demissao is null then '' else ' (desligamento)' end, ', ' order by b.nome) into v_quem from fechamento_folha.banco_horas_mes(p_competencia) b where b.pagar > b.saldo;
  if v_quem is not null then raise exception 'Banco de horas acima do saldo: %. Corrija antes de gerar o arquivo.', v_quem; end if;

  -- os recados e o prêmio de cada pessoa saem da mesma leitura
  select (select jsonb_agg(i.item order by i.item ->> 'aba', i.item ->> 'colaborador', i.matricula, i.item ->> 'origem', (i.item ->> 'id')::bigint) from fechamento_folha.itens_mes(p_competencia, true) i where i.envio is null),
         (select jsonb_object_agg(q.matricula, q.valor) from (select p.matricula, sum(p.premio) as valor from fechamento_folha.premio_pessoa(p_competencia) p
                                                                         where p.matricula in (select f.matricula from fechamento_folha.dias_folha(p_competencia) f) group by p.matricula) q)
    into v_itens, v_premios;
  if v_itens is null then raise exception 'Não há nada a enviar.'; end if;
  select string_agg(distinct i ->> 'colaborador', ', ') into v_quem from jsonb_array_elements(v_itens) i
   where i ->> 'origem' in ('lancamento', 'correcao') and i ->> 'matricula' not in (select f.matricula from fechamento_folha.dias_folha(p_competencia) f);
  if v_quem is not null then raise exception 'Fora do Fechamento deste mês, com lançamento a enviar: %. Exclua o lançamento antes de gerar o arquivo.', v_quem; end if;
  insert into fechamento_folha.envios (competencia, numero)
  select p_competencia, coalesce(max(e.numero), 0) + 1 from fechamento_folha.envios e where e.competencia = p_competencia returning numero into v_num;

  update fechamento_folha.lancamentos l set envio = v_num, texto = i.texto, valor = i.valor, horas_mes = i.horas_mes
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text, valor numeric, horas_mes integer) where i.origem = 'lancamento' and l.id = i.id;
  update fechamento_folha.correcoes c set envio = v_num, texto = i.texto
    from jsonb_to_recordset(v_itens) i(origem text, id bigint, texto text) where i.origem = 'correcao' and c.id = i.id;
  insert into fechamento_folha.admissao_descontos (competencia, matricula, assistencial, vale_refeicao, vale_transporte, envio, texto)
  select p_competencia, i.matricula, i.assistencial, i.vale_refeicao, i.vale_transporte, v_num, i.texto
    from jsonb_to_recordset(v_itens) i(origem text, matricula text, assistencial boolean, vale_refeicao boolean, vale_transporte boolean, texto text) where i.origem = 'admissao'
  on conflict (competencia, matricula) do update set envio = excluded.envio, texto = excluded.texto;

  -- o prêmio de todos, a partir do primeiro envio com a Premiação concluída: é com ele que a próxima mudança é comparada
  if exists (select 1 from fechamento_folha.premio_enviado x where x.competencia = p_competencia)
     or exists (select 1 from fechamento_folha.etapas e where e.competencia = p_competencia and e.etapa = 'premiacao' and e.concluida) then
    insert into fechamento_folha.premio_enviado (competencia, matricula, envio, valor, texto)
    select p_competencia, coalesce(i.matricula, p.key), v_num, coalesce(i.valor, p.value::numeric), i.texto
      from jsonb_each_text(coalesce(v_premios, '{}')) p
      full join (select x.* from jsonb_to_recordset(v_itens) x(origem text, matricula text, valor numeric, texto text) where x.origem = 'premio') i on i.matricula = p.key;
  end if;
  return jsonb_build_object('numero', v_num, 'itens', (select jsonb_agg(x || jsonb_build_object('envio', v_num) order by n) from jsonb_array_elements(v_itens) with ordinality k(x, n)));
end $$;

-- ───────────────────────── Botões ─────────────────────────
-- Confere uma ou várias pessoas de uma vez. O total é o que estava na tela: se o de alguém já mudou, ninguém é conferido.
create or replace function tata_plus.folha_conferir(p_competencia text, p_itens jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_sub text[] := coalesce(tata_plus.minha_subarvore(), '{}'); v_quem text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::conferir-fechamento') is not true then
    raise exception 'Você não tem permissão para conferir.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then   -- sem ver o total, conferiria às cegas
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if not fechamento_folha.competencia_aberta(p_competencia) then raise exception 'Este mês está fechado ou ainda não começou.'; end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para conferir de janeiro de 2027 em diante.'; end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or p_itens = '[]' then raise exception 'Escolha quem conferir.'; end if;
  if (select count(*) > count(distinct coalesce(x ->> 'matricula', '')) from jsonb_array_elements(p_itens) x) then raise exception 'A mesma pessoa veio duas vezes.'; end if;
  if dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) is not true and exists (select 1 from jsonb_array_elements(p_itens) x where (x ->> 'matricula' = any(v_sub)) is not true) then
    raise exception 'Há pessoas que não são da sua equipe.' using errcode = '42501';
  end if;

  select case when count(*) = 1 then coalesce(min(p.nome), 'uma pessoa') else nullif(count(*), 0) || ' pessoas' end into v_quem
    from jsonb_to_recordset(p_itens) x(matricula text, total numeric)
    left join fechamento_folha.pagamento_pessoa(p_competencia) p on p.matricula = x.matricula
   where p.total is distinct from x.total or x.total is null;
  if v_quem is not null then raise exception 'O total de % mudou. Atualize a página e confira de novo.', v_quem; end if;

  insert into fechamento_folha.conferencias as k (competencia, matricula, total_conferido)
  select p_competencia, x.matricula, x.total from jsonb_to_recordset(p_itens) x(matricula text, total numeric) order by x.matricula   -- sempre na mesma ordem: duas conferências juntas não se travam
  on conflict (competencia, matricula) do update set total_conferido = excluded.total_conferido where k.total_conferido <> excluded.total_conferido;
  return jsonb_build_object('ok', true);
exception when data_exception then raise exception 'Total inválido. Atualize a página.';
end $$;

-- Concluir trava os lançamentos daquela aba; reabrir solta. Só com o mês aberto.
create or replace function tata_plus.folha_etapa(p_competencia text, p_etapa text, p_concluida boolean)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_fechada boolean; v_falta text;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::concluir-etapa') is not true then
    raise exception 'Você não tem permissão para concluir ou reabrir etapas.' using errcode = '42501';
  end if;
  if dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) is not true then
    raise exception 'A etapa vale para todas as unidades: só o RH pode concluir ou reabrir.' using errcode = '42501';
  end if;
  if (p_etapa in ('gorjeta', 'premiacao', 'lancamentos') and p_concluida is not null) is not true then raise exception 'Etapa inválida.'; end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para mudar de janeiro de 2027 em diante.'; end if;
  select c.fechada into v_fechada from fechamento_folha.competencias c where c.competencia = p_competencia for update;   -- espera quem estiver lançando
  if v_fechada is not false then raise exception 'Este mês está fechado ou ainda não começou.'; end if;

  if p_concluida then
    select s.falta into v_falta from fechamento_folha.situacao_etapas(p_competencia) s where s.etapa = p_etapa;
    if v_falta is not null then raise exception '%', v_falta; end if;
  end if;
  insert into fechamento_folha.etapas as e (competencia, etapa, concluida) values (p_competencia, p_etapa, p_concluida)
  on conflict (competencia, etapa) do update set concluida = excluded.concluida where e.concluida <> excluded.concluida;
  return jsonb_build_object('ok', true);
end $$;

-- Fecha o mês. p_total: o total da tela; sem ele, vale a conferência de cada pessoa. Se algo não bater, nada fica gravado.
create or replace function tata_plus.folha_fechar(p_competencia text, p_total numeric default null)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
set statement_timeout to '60s'                         -- a foto do mês leva alguns segundos, e o limite da página é 8
as $$
declare c fechamento_folha.competencias%rowtype; v jsonb; v_texto text; v_falta text; v_n integer; v_total numeric;
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::fechar-mes') is not true then
    raise exception 'Você não tem permissão para fechar o mês.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  if dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) is not true then
    raise exception 'O mês vale para todas as unidades: só o RH pode fechar.' using errcode = '42501';
  end if;
  if p_competencia < '2027-01' then raise exception 'Só dá para fechar de janeiro de 2027 em diante.'; end if;
  select * into c from fechamento_folha.competencias k where k.competencia = p_competencia for update;   -- ninguém lança enquanto o mês fecha
  if c.fechada is not false then raise exception 'Este mês já está fechado ou ainda não começou.'; end if;
  if (now() at time zone 'America/Sao_Paulo')::date <= c.fim then raise exception 'O período vai até %. Só dá para fechar depois.', to_char(c.fim, 'DD/MM/YYYY'); end if;
  select min(k.competencia) into v_texto from fechamento_folha.competencias k where k.competencia >= '2027-01' and k.competencia < p_competencia and not k.fechada;
  if v_texto is not null then raise exception 'Feche antes o mês %.', right(v_texto, 2) || '/' || left(v_texto, 4); end if;

  select string_agg(case s.etapa when 'gorjeta' then 'Gorjeta' when 'premiacao' then 'Premiação' else 'Lançamentos' end, ', ' order by s.etapa) filter (where not s.concluida), string_agg(s.falta, ' ') into v_texto, v_falta
    from fechamento_folha.situacao_etapas(p_competencia) s;
  if v_texto is not null then raise exception 'Ainda falta concluir: %.', v_texto; end if;
  if v_falta is not null then raise exception '% Reabra a etapa para acertar.', v_falta; end if;   -- alguém entrou no mês depois de a etapa ser concluída

  v := fechamento_folha.gravar_foto(p_competencia);   -- o que vem abaixo confere a própria foto; se recusar, ela é desfeita

  select count(*) into v_n from jsonb_array_elements(v -> 'itens') i where i ->> 'envio' is null;
  if v_n > 0 then raise exception 'Há % a enviar à contabilidade.', v_n || case when v_n = 1 then ' item' else ' itens' end; end if;
  select count(*) filter (where k.total_conferido is distinct from p.total), sum(p.total) into v_n, v_total
    from fechamento_folha.pagamento_mes p
    left join fechamento_folha.conferencias k on k.competencia = p.competencia and k.matricula = p.matricula
   where p.competencia = p_competencia;
  if v_n > 0 then raise exception 'Falta conferir %.', v_n || case when v_n = 1 then ' pessoa' else ' pessoas' end; end if;
  if p_total <> v_total then raise exception 'O total do mês mudou. Atualize a página e confira de novo.'; end if;

  update fechamento_folha.competencias k set fechada = true where k.competencia = p_competencia;   -- por último: a trava recusa gravação em mês fechado
  return jsonb_build_object('ok', true);
end $$;

revoke all on function tata_plus.folha_conferir(text, jsonb), tata_plus.folha_etapa(text, text, boolean), tata_plus.folha_fechar(text, numeric) from public, anon;
grant execute on function tata_plus.folha_conferir(text, jsonb), tata_plus.folha_etapa(text, text, boolean), tata_plus.folha_fechar(text, numeric) to authenticated;
revoke all on all functions in schema fechamento_folha from public, anon, authenticated;

-- Se algo não bater, nada desta migration fica. No Fechamento só saem os PJ; na Gorjeta só muda a ordem; as outras abas continuam iguais.
-- Depois, um ensaio com os dados de agora: grava a foto de janeiro, compara as quatro abas com o que mostravam e desfaz.
do $$
declare v jsonb; v_gorjeta jsonb; v_pj text[]; v_n integer; v_dif text;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  select coalesce(array_agg(distinct d.matricula), '{}') into v_pj from dp_rh.colaborador_direitos d
   where d.direito = 'contrato' and d.detalhes ->> 'vinculo' = 'PJ' and not exists (select 1 from dp_rh.colaborador_direitos o where o.matricula = d.matricula and o.direito = 'contrato' and o.detalhes ->> 'vinculo' <> 'PJ');
  v := tata_plus.folha_fechamento('2027-01'); v_gorjeta := tata_plus.folha_gorjeta('2027-01');

  select concat_ws(', ', case when a.premiacao <> tata_plus.folha_premiacao('2027-01') then 'Premiação' end, case when a.variavel <> tata_plus.folha_premio_gorjeta('2027-01') then 'Prêmio + Gorjeta' end,
                         (select min('Gorjeta') from jsonb_object_keys(a.gorjeta || v_gorjeta) k
                           where case when jsonb_typeof(v_gorjeta -> k) = 'array' then (select jsonb_agg(x order by x) from jsonb_array_elements(a.gorjeta -> k) x) is distinct from (select jsonb_agg(x order by x) from jsonb_array_elements(v_gorjeta -> k) x)
                                      else a.gorjeta -> k is distinct from v_gorjeta -> k end)) into v_dif from folha_antes a;
  if v_dif <> '' then raise exception 'Mudou o que não devia: %.', v_dif; end if;
  select count(*) into v_n
    from (select p || jsonb_build_object('salario', round((p ->> 'salario')::numeric, 2)) as p from folha_antes f, jsonb_array_elements(f.fechamento -> 'pessoas') p where p ->> 'matricula' <> all(v_pj)) a full join (select p from jsonb_array_elements(v -> 'pessoas') p) d on d.p = a.p
   where a.p is null or d.p is null;
  if v_n > 0 then raise exception 'O Fechamento de % pessoa(s) não bate.', v_n; end if;
  if (select sum((h ->> 'total')::numeric) from jsonb_array_elements(v -> 'historico') h where h ->> 'competencia' = '2027-01') is distinct from (select sum((p ->> 'total')::numeric) from jsonb_array_elements(v -> 'pessoas') p) then
    raise exception 'O histórico não é a soma das pessoas.';
  end if;
  select count(*) into v_n from folha_antes f where f.fechamento - '{pessoas,itens,historico,pendencias,etapas}'::text[] <> v - '{pessoas,itens,historico,pendencias,etapas,conferir,concluir,fechar}'::text[];
  if v_n > 0 or (v ->> 'conferir' = 'true' and v ->> 'concluir' = 'true' and v ->> 'fechar' = 'true') is not true then raise exception 'O Fechamento não bate.'; end if;

  if (select bool_or(p.falta_apurar) from fechamento_folha.premio_pessoa('2027-01') p) is not true then
    begin
      perform fechamento_folha.gravar_foto('2027-01');
      select concat_ws(', ', case when a.premiacao <> tata_plus.folha_premiacao('2027-01') then 'Premiação' end, case when a.variavel <> tata_plus.folha_premio_gorjeta('2027-01') then 'Prêmio + Gorjeta' end,
                             case when v <> tata_plus.folha_fechamento('2027-01') then 'Fechamento' end,
                             case when v_gorjeta - '{pendencias,editar_presenca}'::text[] <> tata_plus.folha_gorjeta('2027-01') - '{pendencias,editar_presenca}'::text[] then 'Gorjeta' end) into v_dif from folha_antes a;
      raise exception using errcode = 'FOTO1', message = v_dif;
    exception when sqlstate 'FOTO1' then
      if sqlerrm <> '' then raise exception 'A foto do mês não ficou igual à tela: %.', sqlerrm; end if;
    end;
    if exists (select 1 from fechamento_folha.pagamento_mes) or exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = '2027-01') then raise exception 'O ensaio não foi desfeito.'; end if;
  end if;

  if exists (select 1 from pg_proc p where p.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')))
     or exists (select 1 from pg_proc p where p.pronamespace = 'tata_plus'::regnamespace and p.proname like 'folha%' and (has_function_privilege('anon', p.oid, 'execute') or not has_function_privilege('authenticated', p.oid, 'execute')))
     or exists (select 1 from information_schema.role_table_grants g where g.table_schema = 'fechamento_folha' and g.grantee in ('anon', 'authenticated', 'PUBLIC'))
     or exists (select 1 from pg_class c where c.relnamespace = 'fechamento_folha'::regnamespace and c.relkind = 'r' and not c.relrowsecurity) then raise exception 'Acesso errado nas funções ou tabelas.'; end if;
  perform set_config('request.jwt.claims', '', true);
end $$;
drop table folha_antes;
