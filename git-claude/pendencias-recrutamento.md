# Pendências — Recrutamento

Anotações do que ficou para depois na página `compliance/kpis/rh/recrutamento.html`.
Sem dado de pessoa aqui: o repositório é público.

## 1. Consulta processual manual (pessoa fora da base) — anotado em 17/12/2026

**Pedido do dono:** ter um jeito de consultar os processos de uma pessoa que **não está cadastrada** como candidata.

**Como está hoje (para reaproveitar):**
- A consulta automática roda quando a candidatura passa a "Aprovado para teste": o gatilho
  `dp_rh.tg_rec_processos_consulta` chama a edge function `processos-consulta`, que consulta o Escavador pelo CPF,
  confere o nome, conta os processos por tipo, pede o resumo à IA e grava a ficha.
- Cada consulta fica em `dp_rh.rec_processos_consultas`. A origem `teste` grava o resultado sem mexer em nenhuma ficha.
- Custo: R$ 4,50 por consulta. A mesma pessoa consultada nos últimos 60 dias é reaproveitada sem custo
  (pela chave `cpf_ref`, que é um hash do CPF).

**Rascunho do que fazer:**
- Botão de ação no drawer (ex.: "Consulta processual") com id `governanca-kpis-rh-recrutamento::consulta-processual`,
  oculto até liberar. A função do banco confere `pode_botao`.
- Formulário com nome + CPF. A tela mostra a contagem e o resumo e não cria candidatura.
- A edge function passa a aceitar uma consulta sem `candidatura_id` (nome + CPF no corpo, com quem pediu
  vindo do login).
- Se a pessoa virar candidata depois, a consulta automática reaproveita o resultado pelo `cpf_ref`, sem pagar de novo.

**A decidir com o dono:**
- Quem pode usar (só RH? recrutadores?).
- Se o resultado fica guardado e por quanto tempo. É CPF de quem não é candidato, então vale a LGPD:
  finalidade e prazo.
- Se a tela mostra o custo e pede confirmação antes de consultar, e se haverá limite por mês.
- Validação jurídica (Lei 9.029/95), igual à consulta automática: usar ações trabalhistas movidas pela pessoa pode ser
  visto como discriminatório.
