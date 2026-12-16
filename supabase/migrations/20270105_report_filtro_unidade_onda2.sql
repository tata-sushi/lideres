-- Report (governanca-kpis-rh-semanal) · Onda 2 do filtro por unidade.
-- Cada função ganha p_unidade text default null. null = empresa toda (resultado idêntico ao anterior).
-- Adicionar parâmetro exige DROP + CREATE (senão vira overload ambíguo com a versão sem argumento).

-- ═══ 1) RECRUTAMENTO ═══════════════════════════════════════════════════════════
drop function if exists tata_plus.report_recrutamento_semanal();
create function tata_plus.report_recrutamento_semanal(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_start date := (date_trunc('week', current_date)::date) - (39*7);
  v_yr    date := date_trunc('year', current_date)::date;   -- 1º de janeiro do ano
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with base as (   -- "Candidatos contatados" do funil: candidatura com entrevista no ano (ou cadastro no ano, sem entrevista/teste)
      select c.id, lower(btrim(c.nome)) nome_k, c.status_entrevista
      from dp_rh.rec_candidaturas c
      where coalesce(btrim(c.nome),'') <> ''
        and (p_unidade is null or c.unidade = p_unidade)
        and (
          c.data_entrevista >= v_yr
          or exists(select 1 from dp_rh.rec_entrevistas e where e.candidatura_id = c.id and e.data >= v_yr)
          or (c.data_entrevista is null
              and not exists(select 1 from dp_rh.rec_entrevistas e where e.candidatura_id = c.id and e.data is not null)
              and not exists(select 1 from dp_rh.rec_teste_dias t where t.candidatura_id = c.id and t.data_teste is not null)
              and c.created_at >= v_yr)
        )
    ),
    tnome as (   -- dias de teste no ano, por nome de candidato (unidade = a da candidatura, p/ o funil fechar)
      select lower(btrim(c.nome)) nome_k, t.status
      from dp_rh.rec_teste_dias t
      join dp_rh.rec_candidaturas c on c.id = t.candidatura_id
      where t.data_teste >= v_yr and coalesce(btrim(c.nome),'') <> ''
        and (p_unidade is null or c.unidade = p_unidade)
    ),
    vg as (      -- vagas da unidade (ou todas)
      select status_vaga, data_solicitacao, data_contratacao
      from dp_rh.vagas
      where p_unidade is null or unidade = p_unidade
    )
    select jsonb_build_object(
      'vagas_abertas', (select count(*) from vg where status_vaga = 'Aberta'),
      'vagas_total',   (select count(*) from vg),
      'vagas_abertas_ano',  (select count(*) from vg where data_solicitacao >= v_yr),
      'vagas_fechadas_ano', (select count(*) from vg where data_contratacao >= v_yr),
      -- funil (por candidato, igual à página de Recrutamento)
      'contatados_ano',  (select count(*) from base),
      'entrevistas_ano', (select count(*) from base where status_entrevista in ('Aprovado para teste','Não selecionado')),
      'testes_ano',      (select count(distinct nome_k) from tnome where status in ('Contratado','Não contratado')),
      'contratacoes_ano',(select count(distinct nome_k) from tnome where status = 'Contratado'),
      'aproveitamento_ano', (
        select case when (select count(*) from base) > 0
                    then round(100.0 * (select count(distinct nome_k) from tnome where status='Contratado') / (select count(*) from base), 1)
                    else null end),
      'semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(w.ws,'YYYY-MM-DD'),
          'vagas_abertas',  (select count(*) from vg v where v.data_solicitacao >= w.ws and v.data_solicitacao < w.ws + 7),
          'vagas_fechadas', (select count(*) from vg v where v.data_contratacao >= w.ws and v.data_contratacao < w.ws + 7),
          'entrevistas',    (select count(*) from dp_rh.rec_entrevistas e
                              where e.data >= w.ws and e.data < w.ws + 7
                                and e.status in ('Aprovado para teste','Não selecionado')
                                and (p_unidade is null or exists(select 1 from dp_rh.rec_candidaturas c
                                                                  where c.id = e.candidatura_id and c.unidade = p_unidade))),
          'testes',         (select count(*) from dp_rh.rec_teste_dias t
                              where t.data_teste >= w.ws and t.data_teste < w.ws + 7
                                and t.status in ('Contratado','Não contratado')
                                and (p_unidade is null or exists(select 1 from dp_rh.rec_candidaturas c
                                                                  where c.id = t.candidatura_id and c.unidade = p_unidade)))
        ) order by w.ws)
        from (select generate_series(v_start, (date_trunc('week', current_date)::date), interval '7 day')::date as ws) w
      ), '[]'::jsonb)
    )
  );
end
$function$;
revoke all on function tata_plus.report_recrutamento_semanal(text) from public, anon;
grant execute on function tata_plus.report_recrutamento_semanal(text) to authenticated, service_role;

-- ═══ 2) PERÍODO DE EXPERIÊNCIA ═════════════════════════════════════════════════
-- Unidade da avaliação = a da época (snapshot); se não houver, a do cadastro atual.
drop function if exists tata_plus.report_experiencias_resumo();
create function tata_plus.report_experiencias_resumo(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_ano date := date_trunc('week', (date_trunc('year', current_date)::date) + 6)::date;
  v_40  date := (date_trunc('week', current_date)::date) - (39*7);
  v_wknow date := date_trunc('week', current_date)::date;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode='42501';
  end if;
  return (
  with base as (
    select p.matricula, (current_date - p.data_admissao)::int as dias
    from tata_plus.profiles p
    where coalesce(p.status,'')='Ativo' and p.data_admissao is not null and p.data_admissao >= date '2026-04-01'
      and (p_unidade is null or p.unidade = p_unidade)
  ),
  ev as (
    select a.alvo_matricula as matricula,
      bool_or(a.periodo=1) as t1,
      bool_or((a.decisao->>'continua_2p')::boolean) filter (where a.periodo=1) as e1,
      bool_or(a.periodo=2) as t2,
      bool_or((a.decisao->>'efetivar')::boolean) filter (where a.periodo=2) as e2
    from dp_rh.avaliacoes a join dp_rh.avaliacao_modelos m on m.id=a.modelo_id
    where m.slug in ('exp14_lider','exp60_lider') and a.estado='consolidada'
    group by a.alvo_matricula
  ),
  st as (
    select b.matricula, b.dias,
      case when coalesce(ev.t2,false) then (case when ev.e2 then 'Av. 2º Período' else 'Não Efetivado 2º' end)
           when coalesce(ev.t1,false) then (case when ev.e1 then 'Av. 1º Período' else 'Não Efetivado 1º' end)
           else '' end as status
    from base b left join ev on ev.matricula=b.matricula
  ),
  av as (
    select periodo, c2p, efe, pass_dia from (
      select a.periodo,
        (a.decisao->>'continua_2p')::boolean as c2p,
        (a.decisao->>'efetivar')::boolean as efe,
        case when coalesce((a.snapshot->>'data_admissao')::date, p.data_admissao) is not null
             then coalesce((a.snapshot->>'data_admissao')::date, p.data_admissao) + (case when a.periodo=1 then 14 else 60 end)
             else a.data_referencia end as pass_dia
      from dp_rh.avaliacoes a
      join dp_rh.avaliacao_modelos m on m.id=a.modelo_id
      left join tata_plus.profiles p on p.matricula = a.alvo_matricula
      where m.slug in ('exp14_lider','exp60_lider') and a.estado='consolidada'
        and (p_unidade is null or coalesce(a.snapshot->>'unidade', p.unidade) = p_unidade)
    ) q
    where pass_dia >= v_ano
  ),
  sat as (
    select a.periodo, a.media
    from dp_rh.avaliacoes a join dp_rh.avaliacao_modelos m on m.id=a.modelo_id
    where m.slug in ('exp14_colab','exp60_colab') and a.estado='consolidada'
      and a.media is not null and a.data_referencia >= v_ano
      and (p_unidade is null or coalesce(a.snapshot->>'unidade',
            (select pu.unidade from tata_plus.profiles pu where pu.matricula = a.alvo_matricula)) = p_unidade)
  ),
  satl as (
    select a.media
    from dp_rh.avaliacoes a join dp_rh.avaliacao_modelos m on m.id=a.modelo_id
    where m.slug in ('exp14_lider','exp60_lider') and a.estado='consolidada'
      and a.media is not null and a.data_referencia >= v_ano
      and coalesce(a.criado_por,'') <> 'baseline_media4'
      and (p_unidade is null or coalesce(a.snapshot->>'unidade',
            (select pu.unidade from tata_plus.profiles pu where pu.matricula = a.alvo_matricula)) = p_unidade)
  ),
  itens as (
    select m.slug, it->>'id' as item_id, it->>'dimensao' as dim
    from dp_rh.avaliacao_modelos m, jsonb_array_elements(m.form->'itens') it
    where m.slug in ('exp14_colab','exp60_colab','exp14_lider','exp60_lider') and it ? 'dimensao'
  ),
  resp as (
    select m.slug, r.respostas
    from dp_rh.avaliacoes a
    join dp_rh.avaliacao_modelos m on m.id=a.modelo_id
    join dp_rh.avaliacao_respostas r on r.avaliacao_id=a.id
    where m.slug in ('exp14_colab','exp60_colab','exp14_lider','exp60_lider') and a.estado='consolidada'
      and a.data_referencia >= v_40 and r.respostas is not null
      and coalesce(a.criado_por,'') <> 'baseline_media4'
      and (p_unidade is null or coalesce(a.snapshot->>'unidade',
            (select pu.unidade from tata_plus.profiles pu where pu.matricula = a.alvo_matricula)) = p_unidade)
  ),
  vals as (
    select resp.slug, itens.dim, (kv.value)::numeric as val
    from resp
    join lateral jsonb_each_text(resp.respostas) kv(key,value) on true
    join itens on itens.slug=resp.slug and itens.item_id=kv.key
    where kv.value ~ '^[0-9.]+$'
  ),
  dimavg as (
    select slug, dim, avg(val) as media from vals group by slug, dim
  ),
  ord(dim, pos) as (values
    ('Trabalho',1),('Treinamento',2),('Equipe',3),('Informações do Trabalho',4),
    ('Comunicação',5),('Canais e Processos',6),('Liderança',7),('Recursos e Orientações',8),('Clima',9)),
  ord_l(dim, pos) as (values
    ('Técnico',1),('Maturidade',2),('Adaptação',3),('Responsabilidade',4),('Comportamental',5),('Ética',6),
    ('Relacionamento',7),('Comunicação',8),('Segurança/Higiene',9),('Organização',10),('Disciplina',11),
    ('Qualidade',12),('Aprendizagem',13),('Assiduidade',14),('Uniforme',15),('Cultura',16))
  select jsonb_build_object(
    'em_experiencia', (select count(*) from st where status in ('','Av. 1º Período')),
    'p1', (select count(*) from st where status=''),
    'p2', (select count(*) from st where status='Av. 1º Período'),
    'vencidas', (select count(*) from st where (status='' and dias>14) or (status='Av. 1º Período' and dias>60)),
    'aprov_p1_num', (select count(*) from av where periodo=1 and c2p),
    'aprov_p1_den', (select count(*) from av where periodo=1),
    'aprov_p2_num', (select count(*) from av where periodo=2 and efe),
    'aprov_p2_den', (select count(*) from av where periodo=2),
    'sat_p1_media', (select round(avg(media),2) from sat where periodo=1),
    'sat_p2_media', (select round(avg(media),2) from sat where periodo=2),
    'score_lider', (select round(avg(media),2) from satl),
    'score_colab', (select round(avg(media),2) from sat),
    'radar', coalesce((
      select jsonb_agg(jsonb_build_object(
        'dim', ord.dim,
        'p1', (select round(media,2) from dimavg where slug='exp14_colab' and dim=ord.dim),
        'p2', (select round(media,2) from dimavg where slug='exp60_colab' and dim=ord.dim)
      ) order by ord.pos) from ord
    ), '[]'::jsonb),
    'radar_lider', coalesce((
      select jsonb_agg(jsonb_build_object(
        'dim', ord_l.dim,
        'p1', (select round(media,2) from dimavg where slug='exp14_lider' and dim=ord_l.dim),
        'p2', (select round(media,2) from dimavg where slug='exp60_lider' and dim=ord_l.dim)
      ) order by ord_l.pos) from ord_l
    ), '[]'::jsonb),
    'semanas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'semana', to_char(w.ws,'YYYY-MM-DD'),
        'p1', (select count(*) from av where av.periodo=1 and av.c2p and date_trunc('week',av.pass_dia)::date = w.ws),
        'p2', (select count(*) from av where av.periodo=2 and av.efe and date_trunc('week',av.pass_dia)::date = w.ws)
      ) order by w.ws)
      from (select generate_series(v_40, v_wknow, interval '7 day')::date as ws) w
    ), '[]'::jsonb)
  ));
end $function$;
revoke all on function tata_plus.report_experiencias_resumo(text) from public, anon;
grant execute on function tata_plus.report_experiencias_resumo(text) to authenticated, service_role;

-- ═══ 3) BANCO DE HORAS ═════════════════════════════════════════════════════════
-- banco_horas não tem unidade: entra pela matrícula (profiles). feriados_horas tem unidade própria.
drop function if exists tata_plus.report_bancohoras_resumo();
create function tata_plus.report_bancohoras_resumo(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'dp_rh', 'tata_plus', 'public'
as $function$
declare
  v_ult date := (select max(data) from dp_rh.banco_horas);
  v_ano int  := extract(year from current_date)::int;
  -- matrículas da unidade (null = empresa toda)
  v_mats text[] := case when p_unidade is null then null
                        else array(select pf.matricula from tata_plus.profiles pf where pf.unidade = p_unidade) end;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    -- Saldo atual = saldo POSITIVO da foto mais recente (sem deduzir os negativos).
    'saldo_atual', (select round(coalesce(sum(saldo) filter (where tipo = 'Positivas'),0))
                     from dp_rh.banco_horas where data = v_ult and (v_mats is null or matricula = any(v_mats))),
    'colab_negativo', (select count(distinct matricula)
                        from dp_rh.banco_horas where data = v_ult and tipo = 'Negativas' and saldo < 0
                          and (v_mats is null or matricula = any(v_mats))),
    'colab_total', (select count(distinct matricula) from dp_rh.banco_horas
                     where data = v_ult and (v_mats is null or matricula = any(v_mats))),
    'pagas_ano', (select round(coalesce(sum(saldo),0))
                   from dp_rh.banco_horas where tipo = 'Pagas' and extract(year from data) = v_ano
                     and (v_mats is null or matricula = any(v_mats))),
    'semanas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'semana', to_char(date_trunc('week', d.data)::date,'YYYY-MM-DD'),
        'pos',   (select round(coalesce(sum(saldo),0))  from dp_rh.banco_horas b where b.data=d.data and b.tipo='Positivas'
                    and (v_mats is null or b.matricula = any(v_mats))),
        'neg',   (select round(coalesce(-sum(saldo),0)) from dp_rh.banco_horas b where b.data=d.data and b.tipo='Negativas'
                    and (v_mats is null or b.matricula = any(v_mats))),
        'pagas', (select round(coalesce(sum(saldo),0))  from dp_rh.banco_horas b where b.data=d.data and b.tipo='Pagas'
                    and (v_mats is null or b.matricula = any(v_mats)))
      ) order by d.data)
      from (select distinct data from dp_rh.banco_horas order by data desc limit 40) d
    ), '[]'::jsonb),
    'feriados_ano', (select count(distinct data_feriado) from dp_rh.feriados_horas
                      where extract(year from data_feriado) = v_ano
                        and (p_unidade is null or unidade = p_unidade)),
    'feriados_horas', (
      with fh as (
        select lower(btrim(decisao)) dec,
               coalesce(nullif(substring(horas from '(\d+)\s*[hH]'),'')::numeric,0)
             + coalesce(nullif(substring(horas from '[hH]\s*(\d+)'),'')::numeric,0)/60.0 as hrs
        from dp_rh.feriados_horas
        where extract(year from coalesce(data_feriado, created_at::date)) = v_ano
          and (p_unidade is null or unidade = p_unidade)
      )
      select jsonb_build_object(
        'pagas',       round(coalesce(sum(hrs) filter (where dec = 'pagamento'),0)),
        'sem_direito', round(coalesce(sum(hrs) filter (where dec = 'não tem direito'),0)),
        'desfrutadas', round(coalesce(sum(hrs) filter (where dec = 'folga'),0))
      ) from fh
    )
  );
end
$function$;
revoke all on function tata_plus.report_bancohoras_resumo(text) from public, anon;
grant execute on function tata_plus.report_bancohoras_resumo(text) to authenticated, service_role;

-- ═══ 4) HEADCOUNT PROGRAMADO × REALIZADO ═══════════════════════════════════════
-- Sem unidade: os números gravados na foto semanal (igual a antes).
-- Com unidade: programado = soma do detalhe da foto (só existe nas semanas em que a foto guardou a quebra;
-- nas demais fica null); realizado = reconstruído de profiles com a mesma regra da foto
-- (hc_programado_tirar_foto: ativos, fora as matrículas 1/9/10, admitidos até o fim da semana),
-- usando data_demissao para voltar no tempo. Usa a unidade atual da pessoa.
drop function if exists tata_plus.report_hc_programado_historico();
create function tata_plus.report_hc_programado_historico(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'tata_plus', 'dp_rh', 'public'
as $function$
begin
  if not tata_plus.gov_tenho_alguma('governanca-kpis-rh-hc','governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;

  return (
    with h as (
      select x.semana,
        case when p_unidade is null then x.total
             when jsonb_typeof(x.detalhe) = 'array' then
               (select coalesce(sum((e->>'total')::int), 0)
                  from jsonb_array_elements(x.detalhe) e
                 where e->>'unidade' = p_unidade)
        end as programado,
        case when p_unidade is null then x.realizado
             else (select count(*)::int
                     from tata_plus.profiles p
                    where p.unidade = p_unidade
                      and coalesce(nullif(regexp_replace(coalesce(p.matricula,''),'[^0-9]','','g'),'')::int, -1) not in (1,9,10)
                      and (p.data_admissao is null or p.data_admissao <= x.semana + 6)
                      and (p.status = 'Ativo' or (p.data_demissao is not null and p.data_demissao > x.semana + 6)))
        end as realizado
      from (select * from dp_rh.hc_programado_historico order by semana desc limit 40) x
    )
    select jsonb_build_object(
      'atual',    (select jsonb_build_object('semana', semana, 'programado', programado, 'realizado', realizado)
                     from h order by semana desc limit 1),
      'anterior', (select jsonb_build_object('semana', semana, 'programado', programado, 'realizado', realizado)
                     from h order by semana desc offset 1 limit 1),
      'semanas', coalesce((
        select jsonb_agg(jsonb_build_object(
          'semana', to_char(semana,'YYYY-MM-DD'),
          'programado', programado,
          'realizado', realizado
        ) order by semana)
        from h
      ), '[]'::jsonb)
    )
  );
end
$function$;
revoke all on function tata_plus.report_hc_programado_historico(text) from public, anon;
grant execute on function tata_plus.report_hc_programado_historico(text) to authenticated, service_role;

-- ═══ 5) CULTURA & CLIMA ════════════════════════════════════════════════════════
-- Clima, feedbacks, reconhecimentos e reclamações trabalhistas filtram por unidade.
-- Ouvidoria (canal anônimo, sem unidade) e Brainstorm (sessão única de líderes) ficam empresa toda.
drop function if exists tata_plus.report_cultura_resumo();
create function tata_plus.report_cultura_resumo(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'tata_plus', 'dp_rh', 'public'
as $function$
declare
  _ano int := extract(year from now())::int;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return (
    with dims as (
      select dimensao, recomendacao, n, media
      from tata_plus.av_clima_resumo__int(null, 0, p_unidade, null)
      where n > 0 and media is not null
    ),
    dims_lider as (
      select dimensao, recomendacao, n, media
      from tata_plus.av_clima_resumo_grupo__int('lider', null, 0, p_unidade, null)
      where n > 0 and media is not null
    ),
    bs as (
      select word, count, categoria
      from tata_plus.brainstorm_palavras__int('Brainstorm Geral')
    )
    select jsonb_build_object(
      'score_clima', (select round(sum(media*n)/nullif(sum(n),0),2) from dims where not coalesce(recomendacao,false)),
      'feedbacks_clima', (select count(*) from dp_rh.clima_respostas where texto is not null and btrim(texto) <> ''
                            and (p_unidade is null or unidade = p_unidade)),
      'feedbacks_rh',    (select count(*) from dp_rh.rh_registros where p_unidade is null or unidade = p_unidade),
      'recon_total',     (select count(*) from dp_rh.reconhecimentos r
                           where p_unidade is null
                              or exists(select 1 from tata_plus.profiles pf
                                         where pf.matricula = r.para_matricula and pf.unidade = p_unidade)),
      'ouv_ano',      (select count(*) from dp_rh.ouvidoria where extract(year from coalesce(data_ocorrido, created_at::date)) = _ano),
      'rt_ano',       (select count(*) from dp_rh.reclamacoes where extract(year from data_notificacao) = _ano
                         and (p_unidade is null or unidade = p_unidade)),
      'rt_gasto_ano', (select coalesce(sum(valor_quitacao),0) from dp_rh.reclamacoes where extract(year from data_notificacao) = _ano
                         and (p_unidade is null or unidade = p_unidade)),
      'clima_dims', coalesce((
        select jsonb_agg(jsonb_build_object('dimensao', dimensao, 'media', media, 'n', n, 'rec', coalesce(recomendacao,false)))
        from dims
      ), '[]'::jsonb),
      'clima_dims_lider', coalesce((
        select jsonb_agg(jsonb_build_object('dimensao', dimensao, 'media', media, 'n', n, 'rec', coalesce(recomendacao,false)))
        from dims_lider
      ), '[]'::jsonb),
      'brainstorm', coalesce((
        select jsonb_agg(jsonb_build_object('w', word, 'n', count, 'cat', coalesce(categoria,'')) order by count desc)
        from bs where coalesce(btrim(word),'') <> ''
      ), '[]'::jsonb)
    )
  );
end
$function$;
revoke all on function tata_plus.report_cultura_resumo(text) from public, anon;
grant execute on function tata_plus.report_cultura_resumo(text) to authenticated, service_role;

-- ═══ 6) PERFORMANCE DAS ÁREAS ══════════════════════════════════════════════════
drop function if exists tata_plus.report_performance_areas();
create function tata_plus.report_performance_areas(p_unidade text default null)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'tata_plus', 'dp_rh', 'public'
as $function$
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-semanal') then
    raise exception 'sem acesso a esta página' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'areas', coalesce((
      select jsonb_agg(jsonb_build_object('rotulo', g.rotulo, 'media', g.media, 'n', g.n) order by g.media desc nulls last)
      from tata_plus.performance_grupo__int('departamento', p_unidade, null) g
      where g.media is not null
    ), '[]'::jsonb)
  );
end
$function$;
revoke all on function tata_plus.report_performance_areas(text) from public, anon;
grant execute on function tata_plus.report_performance_areas(text) to authenticated, service_role;
