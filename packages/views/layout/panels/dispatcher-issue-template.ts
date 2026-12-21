import type { Project } from "@multica/core/types";

// Fork-only customization, see FORK.md: a new issue in the "Products" project
// opens prefilled with the request its lead agent handles, connecting a product.

const DISPATCHER_PROJECT_TITLE = "Products";

/** Ends with a space: the user types the product folder's path right after it. */
export const DISPATCHER_ISSUE_TITLE = "Подключи продукт: ";

export const DISPATCHER_ISSUE_DESCRIPTION = [
  "Путь к папке продукта указан в заголовке. Подключи его к Multica.",
  "",
  "1. Проверь, нет ли уже проекта или агента этого продукта в Multica. Если есть, дубль не создавай, напиши, что нашёл.",
  "2. Поищи в папке продукта команду в любом формате: `Agents/TeamLead.md`, `Team/agents`, `.claude/agents`, `.codex/agents`, роли в `AGENTS.md` и `CLAUDE.md`.",
  "3. Команда есть: подключи продукт с ней — проект, папка, агент Team Lead, руководитель проекта. Новую команду и второго Team Lead не создавай.",
  "4. Команды нет: ничего не создавай. Напиши, где искал, спроси меня, создавать ли Team Lead, и остановись.",
  "5. После моего согласия создай только Team Lead по `AIEngineeringTeam/Guides/EXISTING-PRODUCT.md`. Специалистов подбирает он, а не ты: только из перечня профессий в `AIEngineeringTeam/ONET.db` (таблицы `occupation_data` и `job_titles`), с кодом O*NET, и состав согласует со мной. Запиши это правило в инструкции Team Lead.",
  "6. Существующие файлы продукта не меняй и не удаляй.",
  "",
  "В конце напиши, что создано и что нужно от меня.",
].join("\n");

/**
 * The `create-issue` modal data that prefills the template, or `null` when the
 * project is not the dispatcher's. Matched by title and an agent lead, so it
 * works in every workspace without hardcoded ids. The isolated draft keeps an
 * unfinished draft of another issue intact.
 */
export function dispatcherIssueTemplate(project: Project): Record<string, unknown> | null {
  if (project.title !== DISPATCHER_PROJECT_TITLE) return null;
  if (project.lead_type !== "agent" || !project.lead_id) return null;
  return {
    isolated_draft: true,
    initial_title: DISPATCHER_ISSUE_TITLE,
    initial_description: DISPATCHER_ISSUE_DESCRIPTION,
    project_id: project.id,
    assignee_type: "agent",
    assignee_id: project.lead_id,
    status: "todo",
  };
}
