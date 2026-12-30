-- Headcount › aba Direitos — 1ª etapa: horas do contrato.
-- Cadastro único dos direitos de cada colaborador (contrato e, nas próximas etapas, os benefícios).
-- Nesta etapa só existe o direito 'contrato': vínculo (CLT, Aprendiz, Estágio, PJ) e horas por mês (210 ou 150;
-- PJ sem horas). A Folha lê as horas daqui (dp_rh.contrato_horas_em) para o valor da hora.
-- Regras (decisão do dono, 30/12/2026):
--   * mudança nunca apaga: fecha o registro aberto com data de fim e abre outro;
--   * nenhuma data antes de 01/01/2027 nem antes do dia 1 do mês atual (mês fechado não muda), admin incluído;
--   * aba só para admin por enquanto (bloqueio para quem mais abre o Headcount), liberada depois pelo app.
-- A carga inicial dos 146 ativos roda à parte, direto no banco (identifica pessoas pela matrícula: não vai para o repo).

-- ───────────────────────── Tabela ─────────────────────────
create table if not exists dp_rh.colaborador_direitos (
  id             uuid primary key default gen_random_uuid(),
  matricula      text not null,
  direito        text not null check (direito in ('contrato')),   -- próximos: vt, vc, ajuda_custo, va, refeicao, medica, wellhub, sesc
  inicio         date not null,
  fim            date,
  detalhes       jsonb not null default '{}'::jsonb,
  criado_em      timestamptz not null default now(),
  atualizado_em  timestamptz,
  atualizado_por text,
  check (fim is null or fim >= inicio)
);
-- um registro aberto por pessoa e direito
create unique index if not exists colaborador_direitos_aberto
  on dp_rh.colaborador_direitos (matricula, direito) where fim is null;
create index if not exists colaborador_direitos_mat on dp_rh.colaborador_direitos (matricula, direito, inicio);

alter table dp_rh.colaborador_direitos enable row level security;
revoke all on dp_rh.colaborador_direitos from public, anon, authenticated;

-- registro (skill controle-de-login-e-logs): quem fez e log geral, por gatilho
create or replace trigger carimbar_atualizacao
  before insert or update on dp_rh.colaborador_direitos
  for each row execute function registro.carimbar_atualizacao();
create or replace trigger registrar_movimentacao
  after insert or update or delete on dp_rh.colaborador_direitos
  for each row execute function registro.registrar_movimentacao('id');
create or replace trigger registrar_truncate
  after truncate on dp_rh.colaborador_direitos
  for each statement execute function registro.registrar_truncate();

-- ───────────────────────── Primeira data que pode mudar ─────────────────────────
create or replace function dp_rh.direitos_data_minima()
returns date
language sql
stable
as $$
  select greatest(date '2027-01-01',
                  date_trunc('month', (now() at time zone 'America/Sao_Paulo'))::date);
$$;
revoke all on function dp_rh.direitos_data_minima() from public, anon, authenticated;

-- ───────────────────────── Leitura (aba Direitos) ─────────────────────────
-- Uma linha por colaborador ativo, com o contrato vigente hoje (ou o primeiro futuro, se ainda não começou).
-- Porta: página + aba; linha pela hierarquia (admin e RH veem todos).
create or replace function public.hc_direitos_listar()
returns table (matricula text, nome text, cargo text, unidade text, departamento text, data_admissao date,
               contrato jsonb, data_minima date)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt    text    := tata_plus.minha_matricula();
  v_todas boolean := dp_rh.ferias_eh_rh(v_mt);
  v_sub   text[]  := tata_plus.minha_subarvore();
  v_hoje  date    := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-hc') then
    raise exception 'sem acesso a esta página';
  end if;
  return query
  select p.matricula::text, p.nome::text, p.cargo::text, p.unidade::text, p.departamento::text, p.data_admissao,
         (select jsonb_build_object('id', d.id, 'inicio', d.inicio, 'fim', d.fim,
                                    'vinculo', d.detalhes->>'vinculo',
                                    'horas', (d.detalhes->>'horas')::int)
            from dp_rh.colaborador_direitos d
           where d.matricula = p.matricula::text and d.direito = 'contrato'
             and (d.fim is null or d.fim >= v_hoje)
           order by (d.inicio <= v_hoje) desc, d.inicio
           limit 1),
         dp_rh.direitos_data_minima()
    from tata_plus.profiles p
   where p.status = 'Ativo'
     and (v_todas or p.matricula::text = any(v_sub))
   order by p.nome;
end $$;
revoke all on function public.hc_direitos_listar() from public, anon;
grant execute on function public.hc_direitos_listar() to authenticated;

-- Histórico de uma pessoa (janela do lápis).
create or replace function public.hc_direitos_historico(p_matricula text)
returns table (id uuid, direito text, inicio date, fim date, detalhes jsonb, atualizado_em timestamptz, atualizado_por text)
language plpgsql
stable
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt text := tata_plus.minha_matricula();
begin
  if not tata_plus.gov_tenho_acesso('governanca-kpis-rh-hc') then
    raise exception 'sem acesso a esta página';
  end if;
  if not dp_rh.ferias_eh_rh(v_mt) and not (p_matricula = any(tata_plus.minha_subarvore())) then
    raise exception 'colaborador fora da sua equipe';
  end if;
  return query
  select d.id, d.direito, d.inicio, d.fim, d.detalhes, d.atualizado_em, d.atualizado_por
    from dp_rh.colaborador_direitos d
   where d.matricula = p_matricula
   order by d.direito, d.inicio desc;
end $$;
revoke all on function public.hc_direitos_historico(text) from public, anon;
grant execute on function public.hc_direitos_historico(text) to authenticated;

-- ───────────────────────── Gravação em lote ─────────────────────────
-- p_mudancas: [{matricula, direito:'contrato', inicio:'AAAA-MM-DD' (opcional), detalhes:{vinculo, horas}}]
-- Fecha o registro aberto na véspera do início e abre um novo. Se o aberto começa no mesmo dia, corrige ele.
-- Porta: botão editar-direitos (inclui página); linha pela hierarquia; autor pelo gatilho de registro.
create or replace function public.hc_direitos_salvar(p_mudancas jsonb)
returns jsonb
language plpgsql
security definer
set search_path to 'tata_plus', 'dp_rh', 'public'
as $$
declare
  v_mt    text    := tata_plus.minha_matricula();
  v_todas boolean;
  v_sub   text[];
  v_min   date    := dp_rh.direitos_data_minima();
  v_hoje  date    := (now() at time zone 'America/Sao_Paulo')::date;
  m       jsonb;
  v_mat   text;
  v_dir   text;
  v_ini   date;
  v_vinc  text;
  v_horas int;
  v_det   jsonb;
  v_ab    dp_rh.colaborador_direitos%rowtype;
  v_n     int := 0;
begin
  if v_mt is null then
    return jsonb_build_object('ok', false, 'erro', 'sem login');
  end if;
  if not tata_plus.pode_botao('governanca-kpis-rh-hc::editar-direitos') then
    return jsonb_build_object('ok', false, 'erro', 'sem permissão para editar direitos');
  end if;
  if jsonb_typeof(p_mudancas) is distinct from 'array' then
    return jsonb_build_object('ok', false, 'erro', 'lista de mudanças inválida');
  end if;
  v_todas := dp_rh.ferias_eh_rh(v_mt);
  v_sub   := tata_plus.minha_subarvore();

  for m in select * from jsonb_array_elements(p_mudancas) loop
    v_mat := nullif(btrim(m->>'matricula'), '');
    v_dir := coalesce(m->>'direito', '');
    v_ini := coalesce(nullif(m->>'inicio', '')::date, greatest(v_min, v_hoje));
    if v_mat is null or not exists (select 1 from tata_plus.profiles where matricula::text = v_mat and status = 'Ativo') then
      raise exception 'Colaborador ativo não encontrado: %', coalesce(v_mat, '(vazio)');
    end if;
    if not v_todas and not (v_mat = any(v_sub)) then
      raise exception 'Colaborador fora da sua equipe: %', v_mat;
    end if;
    if v_dir <> 'contrato' then
      raise exception 'Direito desconhecido: %', v_dir;
    end if;
    if v_ini < v_min then
      raise exception 'Data % antes de % (mês fechado não muda).', to_char(v_ini, 'DD/MM/YYYY'), to_char(v_min, 'DD/MM/YYYY');
    end if;

    v_vinc  := m->'detalhes'->>'vinculo';
    v_horas := nullif(m->'detalhes'->>'horas', '')::int;
    if v_vinc not in ('CLT', 'Aprendiz', 'Estágio', 'PJ') then
      raise exception 'Vínculo inválido: %', coalesce(v_vinc, '(vazio)');
    end if;
    if v_vinc = 'PJ' then
      v_horas := null;                                         -- PJ sem horas: a Folha ignora
    elsif v_horas is null or v_horas not in (210, 150) then
      raise exception 'Horas por mês devem ser 210 ou 150 (matrícula %).', v_mat;
    end if;
    v_det := jsonb_build_object('vinculo', v_vinc, 'horas', v_horas);

    select * into v_ab from dp_rh.colaborador_direitos
     where matricula = v_mat and direito = v_dir and fim is null
     for update;

    if found and v_ab.detalhes = v_det then
      continue;                                                -- nada mudou
    elsif found and v_ab.inicio >= v_ini then
      if v_ab.inicio < v_min then
        raise exception 'O contrato vigente da matrícula % começa em mês fechado; use uma data a partir de %.', v_mat, to_char(v_min, 'DD/MM/YYYY');
      end if;
      update dp_rh.colaborador_direitos set detalhes = v_det, inicio = v_ini where id = v_ab.id;  -- correção do mesmo período
    else
      if found then
        update dp_rh.colaborador_direitos set fim = v_ini - 1 where id = v_ab.id;
      end if;
      insert into dp_rh.colaborador_direitos (matricula, direito, inicio, detalhes)
      values (v_mat, v_dir, v_ini, v_det);
    end if;
    v_n := v_n + 1;
  end loop;

  return jsonb_build_object('ok', true, 'gravadas', v_n);
end $$;
revoke all on function public.hc_direitos_salvar(jsonb) from public, anon;
grant execute on function public.hc_direitos_salvar(jsonb) to authenticated;

-- ───────────────────────── Para a Folha ─────────────────────────
-- Horas do contrato de cada ativo numa data (inteiro; PJ sem horas). Sem registro na data = linha não aparece
-- (antes de 01/01/2027 a Folha continua com a jornada do RHID).
create or replace function dp_rh.contrato_horas_em(p_data date default current_date)
returns table (matricula text, vinculo text, horas int)
language sql
stable
security definer
set search_path to 'dp_rh', 'public'
as $$
  select d.matricula, d.detalhes->>'vinculo', (d.detalhes->>'horas')::int
    from dp_rh.colaborador_direitos d
   where d.direito = 'contrato'
     and d.inicio <= p_data and (d.fim is null or d.fim >= p_data);
$$;
-- uso interno (funções da Folha, security definer); nenhuma página chama direto
revoke all on function dp_rh.contrato_horas_em(date) from public, anon, authenticated;

-- ───────────────────────── Catálogo de acesso ─────────────────────────
insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo) values
  ('governanca-kpis-rh-hc::direitos',        'governanca-kpis-rh-hc', 'Direitos',        'aba',   35, true),
  ('governanca-kpis-rh-hc::editar-direitos', 'governanca-kpis-rh-hc', 'Editar direitos', 'botao', 36, true)
on conflict (aba_id) do nothing;

-- Aba só para admin por enquanto: bloqueia para quem abre o Headcount e não é admin.
insert into tata_plus.governanca_abas_bloqueios (matricula, aba_id)
select g.matricula, 'governanca-kpis-rh-hc::direitos'
  from tata_plus.governanca_acessos_paginas g
  join tata_plus.profiles p on p.matricula = g.matricula
 where g.pagina_id = 'governanca-kpis-rh-hc' and coalesce(p.perfil, '') <> 'admin'
on conflict do nothing;
