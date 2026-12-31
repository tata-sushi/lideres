-- Regra do prêmio dos meses antigos (junho/2024 a dezembro/2026), só para consulta. Separada de premio_regras e premio_metas (2027 em diante).
create table fechamento_folha.premio_regra_historico (
  id bigint generated always as identity primary key,
  competencia text not null references fechamento_folha.competencias (competencia),
  unidade text not null,
  departamento text,                       -- nulo nas linhas de limite, que valem para a unidade
  quadro integer not null default 1,       -- 2: segundo quadro da aba, que não foi usado (Poke, abril/2026)
  ordem integer not null,
  tipo text not null,
  chave text,                              -- qual limite é
  nome text not null,                      -- como está escrito na planilha
  nivel text,
  valor_ponto_aba numeric(14,2),
  valor_ponto_calculo numeric(14,2),
  valor_aba numeric(14,2),                 -- em R$ por ponto; o sinal vem do tipo
  valor_calculo numeric(14,2),
  comparacao text,
  condicao text,
  fonte text not null,
  pessoas integer,
  outros_valores text,
  unidade_planilha text not null,
  arquivo text,
  atualizado_em timestamptz,
  atualizado_por text,
  constraint premio_regra_historico_unica unique nulls not distinct (competencia, unidade, departamento, quadro, ordem, tipo),
  constraint premio_regra_historico_periodo check (competencia < '2027-01'),
  constraint premio_regra_historico_tipo check (tipo in ('desconto','bonus','limite')),
  constraint premio_regra_historico_chave check ((tipo = 'limite') = (chave is not null) and (tipo = 'limite') = (departamento is null)),
  constraint premio_regra_historico_nivel check (nivel in ('Individual','Departamento','Restaurante','Unidade')),
  constraint premio_regra_historico_fonte check (fonte in ('aba','calculo','controle')),
  constraint premio_regra_historico_valores check (coalesce(least(valor_ponto_aba, valor_ponto_calculo, valor_aba, valor_calculo) >= 0, true))
);
alter table fechamento_folha.premio_regra_historico enable row level security;
revoke all on fechamento_folha.premio_regra_historico from public, anon, authenticated, service_role;
revoke all on sequence fechamento_folha.premio_regra_historico_id_seq from public, anon, authenticated, service_role;
create trigger carimbar_atualizacao before insert or update on fechamento_folha.premio_regra_historico for each row execute function registro.carimbar_atualizacao();
create trigger registrar_movimentacao after insert or delete or update on fechamento_folha.premio_regra_historico for each row execute function registro.registrar_movimentacao('competencia', 'id');
create trigger registrar_truncate after truncate on fechamento_folha.premio_regra_historico for each statement execute function registro.registrar_truncate();
create trigger travar_mes_fechado before insert or delete or update on fechamento_folha.premio_regra_historico for each row execute function fechamento_folha.travar_mes_fechado();
create trigger travar_truncate before truncate on fechamento_folha.premio_regra_historico for each statement execute function fechamento_folha.travar_mes_fechado();
