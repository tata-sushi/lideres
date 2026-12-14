-- Recrutamento › Processos: remove o leitor de PDF com IA (botão "Ler PDF com IA" do modal).
--
-- A consulta processual agora é automática (Escavador, ao marcar "Aprovado para teste") e o recrutador
-- ainda pode preencher a ficha à mão. O leitor de PDF saiu da página; aqui sai a porta que só ele usava.
--
-- Fica: dp_rh.rec_processos_ia_config (prompt e chave de liga/desliga), que a edge function
-- processos-consulta continua usando.

drop function if exists public.rec_processos_ia_contexto(uuid);
