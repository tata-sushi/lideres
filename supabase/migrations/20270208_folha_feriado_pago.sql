-- Folha de Pagamento, Prêmio + Gorjeta: feriado pago de cada pessoa no mês, em valor e em minutos, separado do banco de horas.
-- Os campos nascem vazios. O feriado só aparece: o total recebido e os encargos continuam sem ele.

do $antes$
begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('tata_plus.folha_premio_gorjeta(text,integer)')) is distinct from '044fc988e32f5a36e5c86b00723c4c01' then
    raise exception 'folha_premio_gorjeta não é a versão esperada: nada foi mudado.';
  end if;
  perform set_config('lock_timeout', '5s', true);     -- com alguém gravando na tabela, desiste em vez de segurar a página
end $antes$;

alter table fechamento_folha.resultado_mes
  add column feriado         numeric(14,2),            -- valor pago, em R$
  add column feriado_minutos integer,                  -- horas pagas, em minutos
  add constraint resultado_mes_feriado check (least(feriado, feriado_minutos) >= 0);

create or replace function tata_plus.folha_premio_gorjeta(p_competencia text default null, p_meses integer default 13)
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
  select * into c from fechamento_folha.competencias k where k.competencia = coalesce(p_competencia, fechamento_folha.mes_padrao());
  if not found then raise exception 'Mês não encontrado.'; end if;

  return jsonb_build_object(
    'competencia', c.competencia, 've_valores', v_valor,
    'total_meses', (select count(*) from fechamento_folha.competencias k where k.competencia <= c.competencia),
    -- completo falso: mês importado que ainda só tem a gorjeta
    'meses', (select jsonb_agg(jsonb_build_object('competencia', k.competencia, 'inicio', k.inicio, 'fim', k.fim, 'fechada', k.fechada, 'fgts', e.fgts, 'inss', e.inss,
                                                  'completo', not exists (select 1 from fechamento_folha.resultado_mes r where r.competencia = k.competencia and r.premio is null)) order by k.competencia)
                from fechamento_folha.competencias k
                left join lateral (select x.fgts, x.inss from fechamento_folha.encargos x where x.vigente_desde <= k.fim order by x.vigente_desde desc limit 1) e on true),
    'linhas', (select coalesce(jsonb_agg(jsonb_build_object('competencia', m.competencia, 'matricula', v.matricula, 'nome', v.nome, 'unidade', v.unidade, 'departamento', v.departamento, 'cargo', v.cargo,
                                                            'admissao', v.admissao, 'demissao', v.demissao, 'pontos', v.pontos, 'dias', v.dias, 'dias_periodo', v.dias_periodo,
                                                            'gorjeta', case when v_valor then v.gorjeta end, 'premio', case when v_valor then v.premio end, 'banco_horas', case when v_valor then v.banco_horas end,
                                                            'bonificacao', case when v_valor then v.bonificacao end, 'total', case when v_valor then v.total end,
                                                            'feriado', case when v_valor then r.feriado end, 'feriado_minutos', case when v_valor then r.feriado_minutos end) order by m.competencia, v.nome, v.matricula, v.unidade), '[]')
                 from (select k.competencia from fechamento_folha.competencias k where k.competencia <= c.competencia order by k.competencia desc limit greatest(1, coalesce(p_meses, 13))) m
                 cross join lateral fechamento_folha.variavel_pessoa(m.competencia) v
                 left join fechamento_folha.resultado_mes r on r.competencia = m.competencia and r.matricula = v.matricula and r.unidade = v.unidade   -- só pelo feriado, que não entra no total
                where v_todas or v.matricula = any(v_sub)),
    'transferencias', (select coalesce(jsonb_agg(jsonb_build_object('matricula', t.matricula, 'data', t.desde, 'de', t.antes, 'para', t.unidade) order by t.desde, t.matricula), '[]')
                         from (select l.*, lag(l.unidade) over (partition by l.matricula order by l.desde) as antes from fechamento_folha.lotacoes l) t
                        where t.antes <> t.unidade and t.desde <= c.fim and (v_todas or t.matricula = any(v_sub))),
    -- só no mês aberto, de janeiro/2027 em diante: todos do mês, mesmo sem horas a pagar. saldo_real é o que se mostra; saldo, o limite
    'banco_horas', case when not c.fechada and c.competencia >= '2027-01' then jsonb_build_object(
      'editar', fechamento_folha.etapa_aberta(c.competencia, 'lancamentos') and coalesce(tata_plus.pode_botao('governanca-kpis-rh-folha::novo-lancamento'), false),
      'saldo_em', fechamento_folha.dia_do_saldo(c.competencia),
      'pessoas', (select coalesce(jsonb_agg(jsonb_build_object('matricula', b.matricula, 'saldo', b.saldo, 'saldo_real', b.saldo_real, 'pagar', b.pagar, 'enviado', b.enviado, 'horas_mes', b.horas_mes, 'demissao', b.demissao,
                                                               'salario', case when v_valor and b.salario > 0 then b.salario end, 'valor_hora', case when v_valor then b.valor_hora end) order by b.matricula), '[]')
                    from fechamento_folha.banco_horas_mes(c.competencia) b where v_todas or b.matricula = any(v_sub))) end);
end $$;

do $depois$
declare f record;
begin
  select p.prosecdef, p.provolatile, p.proconfig, has_function_privilege('authenticated', p.oid, 'execute') as logado, has_function_privilege('anon', p.oid, 'execute') as sem_login
    into f from pg_proc p where p.oid = to_regprocedure('tata_plus.folha_premio_gorjeta(text,integer)');
  if not (f.prosecdef and f.provolatile = 's' and f.proconfig = array['search_path=fechamento_folha, tata_plus, public'] and f.logado and not f.sem_login) then
    raise exception 'As permissões de folha_premio_gorjeta não ficaram como antes: nada foi mudado.';
  end if;
end $depois$;
