-- Folha de Pagamento › Premiação: acréscimo no prêmio, lançado à mão. Roteiro: git-claude/folha-base-de-dados.md (Etapa 4).
-- Regra do usuário (30/12/2026): entra inteiro no total da pessoa, mesmo para quem perdeu o prêmio, sem depender de metas nem de dias. O mesmo total vale em todas as abas e no arquivo da contabilidade.
-- Nenhum dado de pessoa neste arquivo.

-- Para se alguém mudou no banco uma função que este arquivo troca, ou se o Fechamento (20270203) ainda não entrou. Depois, guarda o que as abas mostram hoje.
do $$
declare v_nome text;
begin
  select string_agg(x.nome, ', ') into v_nome
    from (values ('fechamento_folha.premio_pessoa(text)', '10810f84f5fc4b95d5eb10ded5123c5c'), ('fechamento_folha.pagamento_pessoa(text)', '6260847888e6f6f30b3db732b7f5f359'),
                 ('fechamento_folha.pendencias_premio(text,text[])', '98943f36956b7836813880fe2f9ddb4a'), ('tata_plus.folha_premiacao(text)', 'afc03a107f1f1930313b36372c6aac1e'), ('tata_plus.folha_fechamento(text)', 'fc85f4a3c35c9a51898005e168c8bf34')) x(nome, md5)
   where not exists (select 1 from pg_proc p where p.oid = to_regprocedure(x.nome) and md5(p.prosrc) = x.md5);
  if v_nome is not null then raise exception 'Mudou no banco: %. Rever este arquivo antes de aplicar.', v_nome; end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', jsonb_build_object('premiacao', tata_plus.folha_premiacao(), 'variavel', tata_plus.folha_premio_gorjeta(null, 1), 'fechamento', tata_plus.folha_fechamento(), 'importado', (
            select tata_plus.folha_premiacao(max(r.competencia)) from fechamento_folha.resultado_mes r where r.competencia < '2027-01' and r.ponto_premio > 0 having max(r.competencia) is not null))::text, false);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- Um por pessoa, unidade e mês.
create table if not exists fechamento_folha.premio_acrescimos (
  competencia    text not null references fechamento_folha.competencias (competencia),
  matricula      text not null,
  unidade        text not null,
  valor          numeric(14,2) not null,
  motivo         text,
  atualizado_em  timestamptz,
  atualizado_por text,
  primary key (competencia, matricula, unidade),
  constraint premio_acrescimos_inicio check (competencia >= '2027-01'),   -- antes disso é histórico
  constraint premio_acrescimos_valor  check (valor > 0),                 -- sem acréscimo, a linha não existe
  constraint premio_acrescimos_motivo check (btrim(motivo) <> '')
);
alter table fechamento_folha.premio_acrescimos enable row level security;
create or replace trigger travar_mes_fechado before insert or update or delete on fechamento_folha.premio_acrescimos for each row execute function fechamento_folha.travar_mes_fechado();
create or replace trigger travar_truncate before truncate on fechamento_folha.premio_acrescimos for each statement execute function fechamento_folha.travar_mes_fechado();
create or replace trigger carimbar_atualizacao before insert or update on fechamento_folha.premio_acrescimos for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao after insert or update or delete on fechamento_folha.premio_acrescimos for each row execute function registro.registrar_movimentacao('competencia', 'matricula', 'unidade');
create or replace trigger registrar_truncate after truncate on fechamento_folha.premio_acrescimos for each statement execute function registro.registrar_truncate();
revoke all on fechamento_folha.premio_acrescimos from public, anon, authenticated;

-- Grava ou troca o acréscimo da pessoa. Valor zero tira. O que tiver ficado em uma unidade em que ela não está mais sai junto.
create or replace function tata_plus.folha_premio_acrescimo_salvar(p_competencia text, p_matricula text, p_unidade text, p_valor numeric, p_motivo text default null)
returns jsonb
language plpgsql
security definer
set search_path to 'fechamento_folha', 'tata_plus', 'public'
as $$
declare v_motivo text := nullif(btrim(p_motivo), ''); v_aqui text[];
begin
  if tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio') is not true then
    raise exception 'Você não tem permissão para lançar acréscimo no prêmio.' using errcode = '42501';
  end if;
  if tata_plus.pode_ver_valores('folha') is not true then
    raise exception 'Você não tem permissão para ver os valores da folha.' using errcode = '42501';
  end if;
  perform fechamento_folha.exigir_etapa_aberta(p_competencia, 'premiacao');
  if (dp_rh.ferias_eh_rh(tata_plus.minha_matricula()) or p_matricula = any(tata_plus.minha_subarvore())) is not true then
    raise exception 'Esta pessoa não é da sua equipe.' using errcode = '42501';
  end if;
  if p_valor is null then raise exception 'Informe o valor.'; end if;
  if p_valor < 0 then raise exception 'O acréscimo não pode ser negativo.'; end if;
  if p_valor <> round(p_valor, 2) or p_valor >= 1000000 then raise exception 'Valor inválido: use até duas casas e menos de 1 milhão.'; end if;
  if length(v_motivo) > 200 then raise exception 'O motivo pode ter até 200 letras.'; end if;

  -- em que unidades ela está na Premiação do mês
  select coalesce(array_agg(e.unidade), '{}') into v_aqui from fechamento_folha.equipe_mes(p_competencia) e where e.matricula = p_matricula and e.ponto_premio > 0;
  if p_valor > 0 and (p_unidade = any(v_aqui)) is not true then raise exception 'Esta pessoa não está na Premiação desta unidade neste mês.'; end if;

  delete from fechamento_folha.premio_acrescimos a where a.competencia = p_competencia and a.matricula = p_matricula and ((p_valor = 0 and a.unidade = p_unidade) or a.unidade <> all(v_aqui));
  if p_valor > 0 then
    insert into fechamento_folha.premio_acrescimos as a (competencia, matricula, unidade, valor, motivo) values (p_competencia, p_matricula, p_unidade, p_valor, v_motivo)
    on conflict (competencia, matricula, unidade) do update set valor = excluded.valor, motivo = excluded.motivo where (a.valor, a.motivo) is distinct from (excluded.valor, excluded.motivo);
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function tata_plus.folha_premio_acrescimo_salvar(text, text, text, numeric, text) from public, anon;
grant execute on function tata_plus.folha_premio_acrescimo_salvar(text, text, text, numeric, text) to authenticated;

-- A de antes, com o acréscimo por último: entra inteiro, mesmo para quem perdeu tudo. No mês gravado, o prêmio da foto já vem com ele.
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
         case when v.zerado is null then round(greatest(0, b.cheio - v.descontos + v.bonus) * b.dias / b.dias_periodo, 2) else 0 end + coalesce(a.valor, 0),
         v.zerado, v.zerado is null and b.dias > 0 and coalesce(t.falta, false), coalesce(t.metas, '[]')
    from base b
    left join total t on t.matricula = b.matricula and t.unidade = b.unidade
    left join fechamento_folha.premio_acrescimos a on a.competencia = p_competencia and a.matricula = b.matricula and a.unidade = b.unidade
    cross join lateral (select coalesce(t.descontos, 0) as descontos, coalesce(t.bonus, 0) as bonus, coalesce(b.saiu, t.zerado) as zerado) v
  union all
  select r.matricula, r.nome, r.unidade, r.departamento, r.cargo, r.ponto_premio, r.admissao, r.demissao, r.dias, r.dias_periodo, f.cheio, f.descontos, f.bonus, r.premio, f.zerado_por, false, f.metas
    from fechamento_folha.premio_mes f
    join fechamento_folha.resultado_mes r on r.competencia = f.competencia and r.matricula = f.matricula and r.unidade = f.unidade
   where f.competencia = p_competencia;
$$;


-- A de antes, com o acréscimo de cada unidade à mostra. O prêmio já vem com ele.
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
                                        'premio_bonus', coalesce(p.bonus, 0), 'premio_acrescimo', case when p.matricula is null then 0 else coalesce(ac.valor, 0) end, 'zerado_por', p.zerado_por, 'falta_apurar', coalesce(p.falta_apurar, false), 'premio', coalesce(p.premio, 0)) order by q.inicio) as partes
      from (select distinct on (e.matricula, e.unidade) e.* from equipe e order by e.matricula, e.unidade, e.inicio desc) q
      left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade
      left join fechamento_folha.gorjeta_pessoa(p_competencia) g on g.matricula = q.matricula and g.unidade = q.unidade
      left join fechamento_folha.premio_pessoa(p_competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
      left join fechamento_folha.premio_acrescimos ac on ac.competencia = p_competencia and ac.matricula = q.matricula and ac.unidade = q.unidade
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


-- A de antes, com o aviso do acréscimo de quem trocou de unidade depois do lançamento.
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
                      where m.matricula = s.matricula and m.codigo = 'S' and m.data between s.data_ocorrencia - 3 and s.data_ocorrencia + 15)
  union all
  select 'Acréscimo fora da conta', a.unidade, coalesce(btrim(p.nome), a.matricula), 'Tem acréscimo lançado, mas não está mais na Premiação desta unidade neste mês. O valor não entra: lance de novo na unidade certa.'
    from fechamento_folha.premio_acrescimos a left join tata_plus.profiles p on p.matricula = a.matricula
   where a.competencia = p_competencia and (p_quem is null or a.matricula = any(p_quem))
     and not exists (select 1 from equipe e where e.matricula = a.matricula and e.unidade = a.unidade and e.ponto_premio > 0);
$$;


-- ───────────────────────── Páginas ─────────────────────────
-- A de antes, com o acréscimo de cada pessoa e se quem está logado pode lançar. Sem ver os valores, nem o motivo aparece.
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
    'unidades', v_unid,
    'orcamento', (select coalesce(jsonb_agg(jsonb_build_object('competencia', q.competencia, 'unidade', q.unidade, 'orcado', q.orcado, 'minimo', q.minimo, 'maximo', q.maximo) order by q.competencia, q.unidade), '[]')
                    from fechamento_folha.meta_pedidos q where left(q.competencia, 4)::integer between v_ano - 1 and v_ano + 1),
    'pessoas', v_pessoas,
    'pendencias', (select coalesce(jsonb_agg(to_jsonb(p) order by p.tipo, p.nome), '[]')
                     from fechamento_folha.pendencias_premio(c.competencia, case when not v_todas then v_sub end) p where v_calc and not c.fechada));
end $$;


-- A de antes. O acréscimo de cada unidade também só aparece para quem vê os valores.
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
                           'partes', (select jsonb_agg(x || '{"gorjeta": null, "premio": null, "valor_ponto": null, "premio_descontos": null, "premio_bonus": null, "premio_acrescimo": null}' order by n) from jsonb_array_elements(g.partes) with ordinality k(x, n))) end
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


-- Se algo não bater, nada desta migration fica: sem acréscimo lançado, as abas mostram o mesmo de antes.
-- Depois, um ensaio com os dados de agora: lança para quem recebeu e para quem perdeu o prêmio, confere o total nas três abas e desfaz.
do $$
declare v jsonb; p jsonb; m jsonb; f jsonb; g jsonb; v_mes text; v_quem jsonb; v_soma numeric; v_n integer; r record;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select x.email from tata_plus.profiles x where x.perfil = 'admin' and x.status = 'Ativo' and x.email is not null order by x.matricula limit 1))::text, true);
  v := current_setting('folha.antes')::jsonb; m := tata_plus.folha_premiacao(); f := tata_plus.folha_fechamento(); v_mes := m ->> 'competencia';
  for r in select * from (values ('Premiação', v -> 'premiacao', m), ('mês importado', v -> 'importado', case when v ->> 'importado' is not null then tata_plus.folha_premiacao(v -> 'importado' ->> 'competencia') end)) x(nome, antes, depois) where jsonb_typeof(x.antes) = 'object' loop
    if (select r.antes || jsonb_build_object('pessoas', coalesce(jsonb_agg(x || '{"acrescimo": 0, "acrescimo_motivo": null}' order by n), '[]')) from jsonb_array_elements(r.antes -> 'pessoas') with ordinality k(x, n)) is distinct from r.depois - 'acrescimo_editar' then
      raise exception 'Mudou o que não devia: %.', r.nome;
    end if;
  end loop;
  if v -> 'variavel' is distinct from tata_plus.folha_premio_gorjeta(null, 1) then raise exception 'Mudou o que não devia: Prêmio + Gorjeta.'; end if;
  if (select (v -> 'fechamento') || jsonb_build_object('pessoas', coalesce(jsonb_agg(x || jsonb_build_object('partes', (select jsonb_agg(y || '{"premio_acrescimo": 0}' order by i) from jsonb_array_elements(x -> 'partes') with ordinality z(y, i))) order by n), '[]'))
        from jsonb_array_elements(v -> 'fechamento' -> 'pessoas') with ordinality k(x, n)) is distinct from f then raise exception 'Mudou o que não devia: Fechamento.'; end if;

  if m ->> 'acrescimo_editar' = 'true' then
    -- quem recebeu e quem perdeu tudo, um de cada, entre os que estão no Fechamento
    select jsonb_agg(q.x || jsonb_build_object('mais', q.mais)) into v_quem
      from (select distinct on (x ->> 'zerado_por' is null) x, case when x ->> 'zerado_por' is null then 10.01 else 20.02 end as mais from jsonb_array_elements(m -> 'pessoas') x
             where x ->> 'matricula' in (select y ->> 'matricula' from jsonb_array_elements(f -> 'pessoas') y) order by x ->> 'zerado_por' is null, x ->> 'matricula', x ->> 'unidade') q;
    begin
      select count(tata_plus.folha_premio_acrescimo_salvar(v_mes, x ->> 'matricula', x ->> 'unidade', (x ->> 'mais')::numeric, 'Ensaio')), sum((x ->> 'mais')::numeric) into v_n, v_soma from jsonb_array_elements(v_quem) x;
      m := tata_plus.folha_premiacao(); g := tata_plus.folha_premio_gorjeta(null, 1); f := tata_plus.folha_fechamento();
      if (select count(*) filter (where (y ->> 'premio')::numeric = (x ->> 'premio')::numeric + (x ->> 'mais')::numeric and y ->> 'acrescimo_motivo' = 'Ensaio' and y -> 'acrescimo' = x -> 'mais') = v_n
                 from jsonb_array_elements(v_quem) x join jsonb_array_elements(m -> 'pessoas') y on y ->> 'matricula' = x ->> 'matricula' and y ->> 'unidade' = x ->> 'unidade') is not true
         or (select sum((x ->> 'premio')::numeric) from jsonb_array_elements(m -> 'pessoas') x) - (select sum((x ->> 'premio')::numeric) from jsonb_array_elements(v -> 'premiacao' -> 'pessoas') x) is distinct from v_soma then raise exception 'O acréscimo não entrou como devia: Premiação.'; end if;
      if (select sum((x ->> 'premio')::numeric) from jsonb_array_elements(g -> 'linhas') x where x ->> 'competencia' = v_mes) - (select sum((x ->> 'premio')::numeric) from jsonb_array_elements(v -> 'variavel' -> 'linhas') x where x ->> 'competencia' = v_mes) is distinct from v_soma then
        raise exception 'O acréscimo não entrou como devia: Prêmio + Gorjeta.';
      end if;
      if (select sum((x ->> 'total')::numeric) from jsonb_array_elements(f -> 'pessoas') x) - (select sum((x ->> 'total')::numeric) from jsonb_array_elements(v -> 'fechamento' -> 'pessoas') x) is distinct from v_soma
         or (select sum((y ->> 'premio_acrescimo')::numeric) from jsonb_array_elements(f -> 'pessoas') x, jsonb_array_elements(x -> 'partes') y) is distinct from v_soma then raise exception 'O acréscimo não entrou como devia: Fechamento.'; end if;
      raise exception using errcode = 'ENSA1', message = 'desfaz';
    exception when sqlstate 'ENSA1' then null;
    end;
  end if;
  if exists (select 1 from fechamento_folha.premio_acrescimos) then raise exception 'O ensaio não foi desfeito.'; end if;
  if exists (select 1 from pg_proc x where x.oid = 'tata_plus.folha_premio_acrescimo_salvar(text,text,text,numeric,text)'::regprocedure and (has_function_privilege('anon', x.oid, 'execute') or not has_function_privilege('authenticated', x.oid, 'execute')))
     or exists (select 1 from pg_proc x where x.pronamespace = 'fechamento_folha'::regnamespace and (has_function_privilege('anon', x.oid, 'execute') or has_function_privilege('authenticated', x.oid, 'execute')))
     or has_table_privilege('authenticated', 'fechamento_folha.premio_acrescimos', 'select') or has_table_privilege('anon', 'fechamento_folha.premio_acrescimos', 'select') then raise exception 'Acesso errado nas funções ou tabelas.'; end if;
  perform set_config('request.jwt.claims', '', true), set_config('folha.antes', '', false);
end $$;
