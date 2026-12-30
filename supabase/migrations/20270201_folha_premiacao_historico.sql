-- Folha de Pagamento › Premiação: a aba passa a ter histórico, como a Gorjeta. Roteiro: git-claude/folha-base-de-dados.md (Etapas 4 e 6).
-- Pedido do usuário (30/12/2026): cada mês anterior a 2027 aparece assim que o prêmio dele é gravado em resultado_mes, sem nova mudança no banco.
-- Esses meses só têm o que foi pago, e são só leitura. Nenhum dado de pessoa neste arquivo.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que a aba mostra hoje.
do $$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'tata_plus.folha_premiacao(text)'::regprocedure) <> '1a992bef6a4e3ec910d4f79172ef1d51' then
    raise exception 'Mudou no banco: folha_premiacao. Rever este arquivo antes de aplicar.';
  end if;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  perform set_config('folha.antes', tata_plus.folha_premiacao()::text, false);
  perform set_config('request.jwt.claims', '', true);
end $$;

-- A de antes, com os meses importados. calculado falso = só o que foi pago: sem regra, metas, descontos nem bônus.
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
  v_calc    boolean;                                  -- falso: mês importado, só com o que foi pago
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
  gente as materialized (
    select * from fechamento_folha.premio_pessoa(c.competencia) where v_calc
    union all
    select i.matricula, i.nome, i.unidade, i.departamento, i.cargo, i.ponto_premio, i.admissao, i.demissao, i.dias, i.dias_periodo, null, null, null, i.premio, null, false, '[]'
      from importado i where i.competencia = c.competencia
  ),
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
            from (select x.unidade, x.valor_ponto, x.pct_min, x.pct_max from fechamento_folha.premio_regras x where x.competencia = c.competencia
                  union all select distinct i.unidade, null::numeric, null::numeric, null::numeric from importado i where i.competencia = c.competencia) r
            left join fechamento_folha.faturamento_mes f on f.competencia = c.competencia and f.unidade = r.unidade),
         (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada) order by k.competencia)
            from fechamento_folha.competencias k where k.competencia >= '2027-01' or k.competencia in (select i.competencia from importado i))
    into v_pessoas, v_unid, v_meses;
  if not v_calc and v_unid = '[]' then raise exception 'O prêmio deste mês ainda não foi importado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor, 'calculado', v_calc,
    'editar',       v_aberta and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::editar-premio'), false),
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

-- Se algo não bater, nada desta migration fica: o mês de hoje continua igual, e cada mês importado mostra todos os que têm prêmio e a mesma soma gravada.
do $$
declare v jsonb; m jsonb; r record;
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated', 'email', (
            select p.email from tata_plus.profiles p where p.perfil = 'admin' and p.status = 'Ativo' and p.email is not null order by p.matricula limit 1))::text, true);
  v := tata_plus.folha_premiacao();
  if v - '{meses,calculado}'::text[] is distinct from current_setting('folha.antes')::jsonb - 'meses' or v -> 'calculado' <> 'true' then raise exception 'O mês aberto mudou.'; end if;
  for r in select k.competencia, count(*) filter (where x.ponto_premio > 0 or x.premio > 0) as pessoas, sum(x.premio) as total
             from fechamento_folha.competencias k left join fechamento_folha.resultado_mes x on x.competencia = k.competencia where k.competencia < '2027-01' group by k.competencia loop
    if (r.pessoas > 0) is distinct from exists (select 1 from jsonb_array_elements(v -> 'meses') q where q ->> 'competencia' = r.competencia) then raise exception 'O mês % não devia estar assim na lista.', r.competencia; end if;
    continue when r.pessoas = 0;
    m := tata_plus.folha_premiacao(r.competencia);
    if (m ->> 'calculado' = 'false' and m ->> 'editar' = 'false' and m ->> 'editar_regra' = 'false' and jsonb_array_length(m -> 'pessoas') = r.pessoas
        and (select sum((p ->> 'premio')::numeric) from jsonb_array_elements(m -> 'pessoas') p) = r.total) is not true then raise exception 'O prêmio de % não bate com o que foi importado.', r.competencia; end if;
  end loop;
  perform set_config('request.jwt.claims', '', true), set_config('folha.antes', '', false);
end $$;
