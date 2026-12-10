-- Onda 1: filtro por unidade (p_unidade text default null) nas RPCs report_* com unidade na origem.
-- Comportamento preservado quando p_unidade is null (empresa toda).

-- 1) FÉRIAS -------------------------------------------------------------------
drop function if exists tata_plus.report_ferias_resumo();
create function tata_plus.report_ferias_resumo(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_m0 date := date_trunc('month', current_date)::date;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with linhas as (
      select f.ini1, f.ini2, f.ini3, f.fim1, f.fim2, f.fim3,
             case
               when f.quitado_motivo is not null then 'quitada'
               when f.ini1 is not null then case when greatest(f.ini1, f.fim1, f.fim2, f.fim3) < current_date then 'gozada' else 'agendada' end
               when d.efetivo <= 0 and dp_rh.ferias_dias_previo(f.gozo_previo) > 0 then 'gozada'
               when d.efetivo <= 0 then 'sem_direito'
               else 'pendente'
             end as situacao
      from dp_rh.ferias f
      join tata_plus.profiles p on p.matricula = f.matricula and p.status = 'Ativo'
        and (p_unidade is null or p.unidade = p_unidade)
      cross join lateral (select dp_rh.ferias_direito_efetivo(f) as efetivo) d
      where f.fim_aqui <= current_date
    ),
    starts as (select unnest(array[ini1,ini2,ini3]) s from linhas)
    select jsonb_build_object(
      'em_ferias', (select count(*) from linhas where
          (ini1 is not null and current_date between ini1 and coalesce(fim1,ini1)) or
          (ini2 is not null and current_date between ini2 and coalesce(fim2,ini2)) or
          (ini3 is not null and current_date between ini3 and coalesce(fim3,ini3))),
      'programadas', (select count(*) from linhas where situacao = 'agendada'),
      'pendentes',   (select count(*) from linhas where situacao = 'pendente'),
      'ferias_ano',  (select count(*) from starts where s is not null and extract(year from s) = extract(year from current_date)),
      'meses', coalesce((
        select jsonb_agg(jsonb_build_object(
          'mes', to_char(m.d,'YYYY-MM'),
          'n', (select count(*) from starts u where u.s >= m.d and u.s < m.d + interval '1 month')
        ) order by m.d)
        from (select (v_m0 + (gs||' month')::interval)::date d from generate_series(0,39) gs) m
      ), '[]'::jsonb),
      'gozadas_meses', coalesce((
        select jsonb_agg(jsonb_build_object(
          'mes', to_char(m.d,'YYYY-MM'),
          'n', (select count(*) from starts u where u.s >= m.d and u.s < m.d + interval '1 month')
        ) order by m.d)
        from (select (v_m0 - (gs||' month')::interval)::date d from generate_series(39,0,-1) gs) m
      ), '[]'::jsonb)
    )
  );
end
$function$;

-- 2) CUSTO DE DESLIGAMENTO -----------------------------------------------------
drop function if exists tata_plus.report_custo_deslig_ano();
create function tata_plus.report_custo_deslig_ano(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_ano int := extract(year from current_date)::int;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'montante_ano', round(coalesce(sum(coalesce(valor_rescisao,0) + coalesce(valor_grrf,0)),0),2),
      'saldo_ano',    round(coalesce(sum(coalesce(saldo_devedor,0)),0),2),
      'custo_ano',    round(coalesce(sum(coalesce(valor_rescisao,0) + coalesce(valor_grrf,0) + coalesce(saldo_devedor,0)),0),2)
    )
    from dp_rh.demissoes
    where extract(year from data_demissao) = v_ano
      and (p_unidade is null or unidade = p_unidade)
  );
end
$function$;

-- 3) DESLIGAMENTOS -------------------------------------------------------------
drop function if exists tata_plus.report_desligamentos_resumo();
create function tata_plus.report_desligamentos_resumo(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_start date := (date_trunc('week', current_date)::date) - (39*7);
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'mes_demissoes', (select count(*) from dp_rh.demissoes
                       where date_trunc('month', data_demissao) = date_trunc('month', current_date)
                         and (p_unidade is null or unidade = p_unidade)),
    'idx_recomendacao', (
      select case when count(*) = 0 then null
             else round(100.0 * count(*) filter (
                    where (respostas->>'recomendaria') ~ '^[0-9]'
                      and (respostas->>'recomendaria')::numeric >= 4) / count(*))
             end
      from dp_rh.desligamento_respostas
      where respondido_em is not null and respostas ? 'recomendaria'
        and (p_unidade is null or unidade = p_unidade)),
    'semanas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'semana', to_char(w.ws,'YYYY-MM-DD'),
        'n', (select count(*) from dp_rh.demissoes d where d.data_demissao >= w.ws and d.data_demissao < w.ws + 7
               and (p_unidade is null or d.unidade = p_unidade))
      ) order by w.ws)
      from (select generate_series(v_start, (date_trunc('week', current_date)::date), interval '7 day')::date as ws) w
    ), '[]'::jsonb),
    'motivos', coalesce((
      select jsonb_agg(jsonb_build_object('label', coalesce(nullif(btrim(rescisao_tipo),''),'(não informado)'), 'n', c) order by c desc)
      from (
        select rescisao_tipo, count(*) c
        from dp_rh.demissoes
        where data_demissao >= v_start
          and (p_unidade is null or unidade = p_unidade)
        group by rescisao_tipo
      ) t
    ), '[]'::jsonb)
  );
end
$function$;

-- 4) ABSENTEÍSMO ---------------------------------------------------------------
drop function if exists tata_plus.report_absenteismo_semanal();
create function tata_plus.report_absenteismo_semanal(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_start date := (date_trunc('week', current_date)::date) - (39*7);
  v_ano   int  := extract(year from current_date)::int;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with base as (
      select a.data_falta as d, a.tipo, lower(coalesce(a.devolutiva,'')) as dev
      from dp_rh.ausencias a
      where coalesce(a.excluido,false) = false
        and (p_unidade is null or a.unidade = p_unidade)
    ),
    flagged as (
      select d,
        ((tipo ilike 'Folga%') or (tipo = 'Banco de Horas') or (tipo ilike 'Trabalhou%')
         or (tipo = 'Falta' and (dev like '%folga%' or dev like '%banco de horas%' or dev like '%trabalh%'))) as abono,
        (tipo = 'Falta') as eh_falta,
        (tipo ilike 'Atestado%' or tipo in ('Licença Nojo','Licença Paternidade')) as is_atestado
      from base
    ),
    uni as (
      select d, eh_falta, is_atestado from flagged where not abono
    )
    select jsonb_build_object(
      'absenteismo_ano', (select count(*) from uni where extract(year from d) = v_ano),
      'faltas_ano',      (select count(*) from uni where eh_falta and extract(year from d) = v_ano),
      'atestados_ano',   (select count(*) from uni where is_atestado and extract(year from d) = v_ano),
      'outros_ano',      (select count(*) from uni where not eh_falta and not is_atestado and extract(year from d) = v_ano),
      'semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(w.ws,'YYYY-MM-DD'),
          'faltas',    (select count(*) from uni u where u.eh_falta    and u.d >= w.ws and u.d < w.ws + 7),
          'atestados', (select count(*) from uni u where u.is_atestado and u.d >= w.ws and u.d < w.ws + 7)
        ) order by w.ws)
        from (select generate_series(v_start, (date_trunc('week', current_date)::date), interval '7 day')::date as ws) w
      ), '[]'::jsonb)
    )
  );
end
$function$;

-- 5) SANÇÕES & MEDICINA --------------------------------------------------------
drop function if exists tata_plus.report_sancoes_medicina_resumo();
create function tata_plus.report_sancoes_medicina_resumo(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_start  date := (date_trunc('week', current_date)::date) - (39*7);
  v_wknow  date := date_trunc('week', current_date)::date;
  v_fut_end date := v_wknow + (39*7);
  v_ano    int  := extract(year from current_date)::int;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with s as (
      select data_ocorrencia as d, lower(btrim(tipo_sancao)) as tp, matricula
      from dp_rh.sancoes
      where (p_unidade is null or unidade = p_unidade)
    ),
    ex as (
      select e.proxima_realizacao as prox
      from dp_rh.exames e
      join tata_plus.profiles p on p.matricula = e.matricula and p.status = 'Ativo'
      where e.realiza_exame
        and (p_unidade is null or p.unidade = p_unidade)
    )
    select jsonb_build_object(
      'sancoes_ano',     (select count(*) from s where extract(year from d) = v_ano),
      'advertidos_ano',  (select count(distinct matricula) from s
                           where extract(year from d) = v_ano and tp in ('advertencia','escrita','verbal')),
      'exames_vencidos', (select count(*) from ex where prox < current_date),
      'exames_avencer',  (select count(*) from ex where prox >= current_date and prox <= current_date + 30),
      'semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(w.ws,'YYYY-MM-DD'),
          'advertencias', (select count(*) from s where s.tp in ('advertencia','escrita','verbal') and s.d >= w.ws and s.d < w.ws + 7),
          'suspensoes',   (select count(*) from s where s.tp = 'suspensao' and s.d >= w.ws and s.d < w.ws + 7)
        ) order by w.ws)
        from (select generate_series(v_start, v_wknow, interval '7 day')::date as ws) w
      ), '[]'::jsonb),
      'exames_semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(w.ws,'YYYY-MM-DD'),
          'n', (select count(*) from ex where ex.prox >= w.ws and ex.prox < w.ws + 7)
        ) order by w.ws)
        from (select generate_series(v_wknow, v_fut_end, interval '7 day')::date as ws) w
      ), '[]'::jsonb)
    )
  );
end
$function$;

-- 6) CARDÁPIO ------------------------------------------------------------------
drop function if exists tata_plus.report_cardapio_resumo();
create function tata_plus.report_cardapio_resumo(p_unidade text default null)
 returns jsonb language plpgsql stable security definer
 set search_path to 'tata_refeicoes', 'tata_plus', 'public'
as $function$
declare
  v_start date := (date_trunc('week', current_date)::date) - (39*7);
  v_lastmon date := (date_trunc('week', current_date)::date) - 7;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with av as (
      select (created_at at time zone 'America/Sao_Paulo')::date as d, nullif(voto,'')::numeric as v
      from tata_refeicoes.cardapio_avaliacoes
      where fonte = 'app' and voto ~ '^[1-5]$'
        and (p_unidade is null or unidade = p_unidade)
    )
    select jsonb_build_object(
      'media_geral', (select round(avg(v),2) from av),
      'avaliacoes_semana', (select count(*) from av where d >= v_lastmon and d < v_lastmon + 7),
      'semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(w.ws,'YYYY-MM-DD'),
          'n', (select count(*) from av where av.d >= w.ws and av.d < w.ws + 7),
          'media', (select round(avg(av.v),2) from av where av.d >= w.ws and av.d < w.ws + 7)
        ) order by w.ws)
        from (select generate_series(v_start, (date_trunc('week', current_date)::date), interval '7 day')::date as ws) w
      ), '[]'::jsonb),
      'distribuicao', coalesce((
        select jsonb_agg(jsonb_build_object('nota', g.nota, 'n', coalesce((select count(*) from av where av.v = g.nota),0)) order by g.nota desc)
        from (select generate_series(1,5) as nota) g
      ), '[]'::jsonb)
    )
  );
end
$function$;

-- Grants (idênticos ao modelo atual: authenticated + service_role; gate interno protege) ----
revoke all on function tata_plus.report_ferias_resumo(text) from public;
grant execute on function tata_plus.report_ferias_resumo(text) to authenticated, service_role;
revoke all on function tata_plus.report_custo_deslig_ano(text) from public;
grant execute on function tata_plus.report_custo_deslig_ano(text) to authenticated, service_role;
revoke all on function tata_plus.report_desligamentos_resumo(text) from public;
grant execute on function tata_plus.report_desligamentos_resumo(text) to authenticated, service_role;
revoke all on function tata_plus.report_absenteismo_semanal(text) from public;
grant execute on function tata_plus.report_absenteismo_semanal(text) to authenticated, service_role;
revoke all on function tata_plus.report_sancoes_medicina_resumo(text) from public;
grant execute on function tata_plus.report_sancoes_medicina_resumo(text) to authenticated, service_role;
revoke all on function tata_plus.report_cardapio_resumo(text) from public;
grant execute on function tata_plus.report_cardapio_resumo(text) to authenticated, service_role;
