-- Staged only; install before governed task integration.
alter table public.approval_tasks add column if not exists task_classification text;
alter table public.approval_tasks add constraint approval_tasks_ncmr_classification_check
check (task_classification is null or
 (lower(entity_type)='ncmr' and task_classification in ('operational','technical')));
-- Existing records remain null until individually reconciled.
-- No historical task classification is inferred.
-- Completion and reassignment guards must preserve the stored classification.
