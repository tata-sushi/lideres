-- Folha de Pagamento, Lançamentos: o que falta para mostrar quem zerou o prêmio, de janeiro/2027 em diante.
-- Em cada parte da pessoa entram o departamento naquela unidade e o motivo por extenso, com a contagem: "3 faltas", "2 faltas e 1 suspensão", "4 dias de atestado nos últimos 60 dias".
-- Só acrescenta campos: o zerado_por, os valores e as contas são os mesmos. E entra no catálogo o botão de copiar o texto, que nasce só para administrador.

-- Para se alguém mudou no banco a função que este arquivo troca. Depois, guarda o que ela devolve hoje.
do $antes$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure('fechamento_folha.pagamento_pessoa(text)')) is distinct from 'da2f7f3ca5e407ec447485f915c8285d' then raise exception 'pagamento_pessoa mudou no banco. Rever este arquivo antes de aplicar.'; end if;
  perform set_config('folha.pagamento_antes', (select coalesce(md5(string_agg(to_jsonb(p)::text, '|' order by c.competencia, p.matricula)), 'nada') from fechamento_folha.competencias c cross join lateral fechamento_folha.pagamento_pessoa(c.competencia) p where c.competencia >= '2027-01'), true);
end $antes$;

create or replace function fechamento_folha.pagamento_pessoa(p_competencia text)
returns table(matricula text, nome text, unidade text, departamento text, cargo text, admissao date, demissao date, dias integer, dias_periodo integer, salario numeric, fixo numeric, gorjeta numeric, premio numeric, extras numeric, descontos numeric, adiantamentos numeric, total numeric, partes jsonb)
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
           jsonb_agg(jsonb_build_object('unidade', q.unidade, 'departamento', q.departamento, 'dias', d.dias, 'presentes', coalesce(a.dias, 0), 'pontos_gorjeta', case when q.unidade in ('Itaim', 'Pinheiros') then q.ponto_gorjeta else 0 end,
                                        'gorjeta', coalesce(g.gorjeta, 0), 'pontos_premio', q.ponto_premio, 'valor_ponto', r.valor_ponto, 'premio_descontos', coalesce(p.descontos, 0),
                                        'premio_bonus', coalesce(p.bonus, 0), 'premio_acrescimo', case when p.matricula is null then 0 else coalesce(ac.valor, 0) end, 'zerado_por', p.zerado_por,
                                        'zerado_texto', case when p.zerado_por = 'Demissão em ' || to_char(q.demissao, 'DD/MM/YYYY') then p.zerado_por else z.texto end, 'falta_apurar', coalesce(p.falta_apurar, false), 'premio', coalesce(p.premio, 0)) order by q.inicio) as partes
      from (select distinct on (e.matricula, e.unidade) e.* from equipe e order by e.matricula, e.unidade, e.inicio desc) q
      left join fechamento_folha.dias_pessoa(p_competencia) d on d.matricula = q.matricula and d.unidade = q.unidade
      left join fechamento_folha.gorjeta_pessoa(p_competencia) g on g.matricula = q.matricula and g.unidade = q.unidade
      left join fechamento_folha.premio_pessoa(p_competencia) p on p.matricula = q.matricula and p.unidade = q.unidade
      left join lateral (                              -- por que zerou, por extenso: as faltas e os atestados com a contagem; a meta marcada à mão, pelo nome. Sem R$
        select string_agg(y.texto, ' e ' order by y.ordem) as texto
          from (select case when x.manual is null and m.automatica = 'faltas' then replace(x.detalhe, ' e 0 suspensão', '')
                            when x.manual is null and m.automatica = 'atestados' then replace(x.detalhe, ', com o período anterior', ' nos últimos 60 dias')
                            else btrim(regexp_replace(m.nome, 'R\$\s*[0-9.,]*\s*', '', 'g')) end as texto, min(m.ordem) as ordem
                  from jsonb_to_recordset(p.metas) x(meta_id bigint, resultado text, manual text, detalhe text) join fechamento_folha.premio_metas m on m.id = x.meta_id where x.resultado = 'zera' group by 1) y) z on true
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

insert into tata_plus.governanca_abas (aba_id, pagina_id, label, tipo, ordem, ativo) values ('governanca-kpis-rh-folha::copiar-premio-zerado', 'governanca-kpis-rh-folha', 'Copiar prêmio zerado', 'botao', 21, true) on conflict (aba_id) do nothing;

-- Sem os dois campos novos, a resposta tem de ser a de antes. E o motivo por extenso existe só em quem zerou.
do $depois$
begin
  if (select coalesce(md5(string_agg((to_jsonb(p) || jsonb_build_object('partes', (select jsonb_agg(x - 'departamento' - 'zerado_texto' order by n) from jsonb_array_elements(p.partes) with ordinality k(x, n))))::text, '|' order by c.competencia, p.matricula)), 'nada')
        from fechamento_folha.competencias c cross join lateral fechamento_folha.pagamento_pessoa(c.competencia) p where c.competencia >= '2027-01') <> current_setting('folha.pagamento_antes') then raise exception 'Mudou mais do que os dois campos novos. Nada foi aplicado.'; end if;
  if exists (select 1 from fechamento_folha.competencias c cross join lateral fechamento_folha.pagamento_pessoa(c.competencia) p cross join lateral jsonb_array_elements(p.partes) x
              where c.competencia >= '2027-01' and not c.fechada and ((x ->> 'zerado_por' is null) <> (x ->> 'zerado_texto' is null) or coalesce(x ->> 'departamento', '') = '' or x ->> 'zerado_texto' like '%R$%')) then raise exception 'Parte sem departamento ou com o motivo errado. Nada foi aplicado.'; end if;
  if has_function_privilege('authenticated', 'fechamento_folha.pagamento_pessoa(text)', 'execute') or has_function_privilege('anon', 'fechamento_folha.pagamento_pessoa(text)', 'execute') then raise exception 'Acesso errado. Nada foi aplicado.'; end if;
end $depois$;
