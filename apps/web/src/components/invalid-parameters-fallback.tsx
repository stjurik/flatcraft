/**
 * Мінімальна структурна форма — `ProfileIssue` (cad-engine) і `ProblemError`
 * (реєстрові `def.validators`, ADR-033) обидва задовольняють її без мапінгу.
 */
interface FallbackIssue {
  readonly which: string;
  readonly message: string;
}

interface InvalidParametersFallbackProps {
  readonly issues: readonly FallbackIssue[];
}

/**
 * Fallback замість 3D-сцени, коли параметри геометрично невалідні (Hotfix
 * 2.9.f, ADR-026). Render-gate у viewport'ах не монтує `<Canvas>` доти, доки
 * `validateProfile` повертає issues — це первинний захист від крашу R3F, а не
 * лише ErrorBoundary-backstop. Кожен issue показуємо як конкретну пораду
 * українською (issue.message уже містить «…до мінімум X.X мм»).
 *
 * На телефоні вікно моделі низьке, тож довгий перелік прокручується всередині.
 * Центрує `my-auto` вкладеного блока, а не `justify-center`: той ховає верх
 * переліку, коли вміст вищий за вікно. `tabIndex` — щоб гортати й з клавіатури.
 */
export function InvalidParametersFallback({ issues }: InvalidParametersFallbackProps) {
  return (
    <div
      role="status"
      tabIndex={0}
      data-testid="invalid-parameters-fallback"
      className="bg-surface-sunken text-fg flex h-full w-full overflow-y-auto px-4 text-center lg:px-6"
    >
      <div className="m-auto flex flex-col items-center gap-3 py-4 lg:py-6">
        <span aria-hidden className="text-3xl">
          📐
        </span>
        <p className="text-sm font-medium">Виправте параметри у формі</p>
        {issues.length > 0 ? (
          <ul className="text-fg-muted max-w-xs list-disc text-left text-xs marker:text-current">
            {issues.map((issue) => (
              <li key={issue.which}>{issue.message}</li>
            ))}
          </ul>
        ) : null}
      </div>
    </div>
  );
}
