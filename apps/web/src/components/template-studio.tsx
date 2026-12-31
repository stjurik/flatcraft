"use client";

import {
  validatePerforation,
  validateProfile,
  type PerforationIssue,
  type ProblemError,
  type ProfileIssue,
} from "@flatcraft/cad-engine";
import type { MaterialChoice } from "@flatcraft/types";
import {
  MaterialSection,
  useDebouncedValue,
  useIsMobile,
  useReducedMotion,
  viewportQuality,
  type MaterialSelection,
} from "@flatcraft/ui";
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import type { z } from "zod";

import { firstIssueCode, track } from "../lib/analytics";
import { bendMatrixIssues } from "../lib/bend-matrix";

import { ExportButton } from "./export-button";

/** Slug'и, проти яких ми ведемо validateProfile / bendMatrixIssues. */
export type TemplateStudioSlug =
  | "l_bracket"
  | "z_bracket"
  | "corner_angle"
  | "wall_shelf"
  | "perforated_panel"
  | "enclosed_shelf"
  | "furniture_leg"
  | "simple_shelf_bracket";

export interface EditorRenderProps<T> {
  readonly value: T;
  readonly onChange: (next: T) => void;
  readonly materialCode: string;
  readonly thicknessMm: number;
  /** Phase 3.0 PR 4: filter полів для product-mode (ADR-027 Рішення 4). */
  readonly visibleFields?: readonly string[];
}

export interface ViewportRenderProps<T> {
  readonly parameters: T;
  readonly thicknessMm: number;
}

export interface TemplateStudioProductMeta {
  /** Name виробу для header (наприклад, «Декоративна перфо-панель»). */
  readonly name: string;
  /** Markdown-опис продукту (для header'а). */
  readonly description: string | null;
  /** Параметри, які виробник фіксує — мерджаться поверх userInput у setParameters. */
  readonly fixedParameters: Record<string, unknown>;
  /** Поля, які користувач редагує — AutoForm рендерить тільки їх. */
  readonly userEditableFields: readonly string[];
}

export interface TemplateStudioProps<T extends Record<string, unknown>> {
  readonly mode: "part" | "product";
  readonly templateSlug: TemplateStudioSlug;
  readonly initialParameters: T;
  readonly materials: ReadonlyArray<MaterialChoice>;
  /**
   * Schema базового шаблону для перевірки isValid (safeParse). Тип навмисно
   * широкий (z.ZodTypeAny): ZodObject з .default()/.refine() — це різні Zod
   * типи з incompatible Input/Output, але для safeParse'у достатньо щоб метод
   * існував. Caller ↔ T consistency гарантована на site of каструвальника.
   */
  readonly schema: z.ZodTypeAny;
  /**
   * `def.validators` (ADR-033 §1, ADR-026 render-gate) — issue #275: раніше
   * `exportDisabled` ігнорував їх і рахував лише `SLUGS_WITH_PROFILE`/
   * `SLUGS_WITH_PERFORATION` (легасі-шлях для шаблонів до Registry), тож
   * `enclosed_shelf` (поза обома сетами) дозволяв експорт при issues з
   * `def.validators` (напр. вироджене ребро жорсткості) — 3D-рендер-гейт уже
   * ховав сцену (`RegistryTemplateViewport`), а кнопка лишалась активною і
   * експорт падав 500 у воркері. Undefined → `[]` (зворотна сумісність,
   * прямі unit-тести `TemplateStudio` без `RegistryTemplateStudio`-обгортки).
   */
  readonly validators?: ReadonlyArray<(params: T, thicknessMm: number) => readonly ProblemError[]>;
  /** testId на root container — `${slug}-studio` за конвенцією. */
  readonly testId: string;
  /** Editor — рендериться у лівій колонці; знає, як побудувати поля для T. */
  readonly renderEditor: (props: EditorRenderProps<T>) => ReactNode;
  /** Viewport — рендериться у правій колонці. */
  readonly renderViewport: (props: ViewportRenderProps<T>) => ReactNode;
  /**
   * Phase 3.0 PR 4: product-mode meta. Обов'язкове коли mode='product'.
   * НЕ використовується у part-mode (ігнорується).
   */
  readonly product?: TemplateStudioProductMeta;
}

const DEFAULT_MATERIAL_CODE = "cold_rolled_steel";
const DEFAULT_THICKNESS_MM = 2.0;

const SLUGS_WITH_BENDS: ReadonlySet<TemplateStudioSlug> = new Set([
  "l_bracket",
  "z_bracket",
  "corner_angle",
  "wall_shelf",
  "enclosed_shelf",
  "furniture_leg",
  "simple_shelf_bracket",
  // ADR-030/031: перфо-монтажна панель — 4 гиби (ребра) → matrix-валідація.
  "perforated_panel",
]);

const SLUGS_WITH_PROFILE: ReadonlySet<TemplateStudioSlug> = new Set([
  "l_bracket",
  "z_bracket",
  "corner_angle",
  "wall_shelf",
  // ADR-030/031: render-gate за rib_height > t+r.
  "perforated_panel",
]);

const SLUGS_WITH_PERFORATION: ReadonlySet<TemplateStudioSlug> = new Set(["perforated_panel"]);

/**
 * Shared studio контейнер для всіх 5 шаблонів — Phase 3.0 PR 4 (ADR-027 Рішення 3).
 *
 * mode='part' (default flow): рендериться повна форма; user стартує з
 * initialParameters і змінює всі поля. Збереження поведінки Phase 2.10.
 *
 * mode='product' (PR 6+): назву й опис показує сторінка, студія — AutoForm з
 * `visibleFields={product.userEditableFields}`. User'ський вхід мерджиться
 * з product.fixedParameters перед передачею у viewport/export. (Тут не
 * викликаємо `resolveProductParams` явно — merge відбувається при setParameters,
 * щоб state завжди містив повні params; защита від обходу — на сервері.)
 *
 * Валідація:
 *   - schema.safeParse: завжди (UX-gate проти Zod-помилок).
 *   - bendMatrixIssues: лише для шаблонів з гибами (перфо-панель ADR-031 — має).
 *   - validateProfile: лише для шаблонів з геометричними assertion'ами
 *     (перфо-панель ADR-031 — rib_height > t+r).
 */
export function TemplateStudio<T extends Record<string, unknown>>({
  mode,
  templateSlug,
  initialParameters,
  materials,
  schema,
  testId,
  renderEditor,
  renderViewport,
  product,
  validators,
}: TemplateStudioProps<T>) {
  // Phase 3.0 PR 4: у product-mode initialParameters — це resolved start
  // (fixed + defaults). Setter merge'ить з fixed щоразу, щоб user не міг
  // обійти fixed через React DevTools.
  const initialResolved = useMemo<T>(() => {
    if (mode === "product" && product) {
      return { ...initialParameters, ...product.fixedParameters } as T;
    }
    return initialParameters;
  }, [mode, product, initialParameters]);

  const [parameters, setParametersState] = useState<T>(initialResolved);

  // Воронка docs/11 §8 — крокові прапорці «дійшов до кроку» (fire-once на сесію
  // студії). `lastConstraint` — щоб `validation_error_shown` не спамив на кожен
  // keystroke, а лише при зміні constraint'а.
  const studioOpenedRef = useRef(false);
  const paramChangedRef = useRef(false);
  const lastConstraintRef = useRef<string | undefined>(undefined);

  useEffect(() => {
    if (studioOpenedRef.current) return;
    studioOpenedRef.current = true;
    track("studio_opened", { template: templateSlug, mode });
  }, [templateSlug, mode]);

  const setParameters = (next: T) => {
    if (!paramChangedRef.current) {
      paramChangedRef.current = true;
      track("param_changed", { template: templateSlug });
    }
    // product-mode: завжди мерджимо поверх fixed (захист від випадкового
    // override через AutoForm).
    if (mode === "product" && product) {
      setParametersState({ ...next, ...product.fixedParameters } as T);
    } else {
      setParametersState(next);
    }
  };

  const [material, setMaterial] = useState<MaterialSelection>({
    materialCode: DEFAULT_MATERIAL_CODE,
    thicknessMm: DEFAULT_THICKNESS_MM,
  });
  const isMobile = useIsMobile();
  const reduced = useReducedMotion();
  const quality = useMemo(() => viewportQuality({ isMobile, reduced }), [isMobile, reduced]);
  const debouncedParameters = useDebouncedValue(parameters, quality.debounceMs);

  const isValid = useMemo(() => schema.safeParse(parameters).success, [schema, parameters]);

  const matrixIssues = useMemo<readonly ProblemError[]>(() => {
    if (!SLUGS_WITH_BENDS.has(templateSlug)) return [];
    return bendMatrixIssues({
      template_slug: templateSlug,
      parameters,
      material_code: material.materialCode,
      thickness_mm: material.thicknessMm,
      // T — generic Record<string, unknown>; ExportRequest очікує union типів
      // конкретних шаблонів. Caller гарантує консистентність slug↔T.
    } as unknown as Parameters<typeof bendMatrixIssues>[0]);
  }, [templateSlug, parameters, material.materialCode, material.thicknessMm]);

  const profileIssues = useMemo<readonly ProfileIssue[]>(() => {
    if (!SLUGS_WITH_PROFILE.has(templateSlug)) return [];
    return validateProfile({
      templateSlug,
      parameters,
      thicknessMm: material.thicknessMm,
    } as unknown as Parameters<typeof validateProfile>[0]);
  }, [templateSlug, parameters, material.thicknessMm]);

  const perforationIssues = useMemo<readonly PerforationIssue[]>(() => {
    if (!SLUGS_WITH_PERFORATION.has(templateSlug)) return [];
    return validatePerforation({
      templateSlug,
      parameters,
    } as unknown as Parameters<typeof validatePerforation>[0]);
  }, [templateSlug, parameters]);

  const defIssues = useMemo<readonly ProblemError[]>(() => {
    if (!validators) return [];
    return validators.flatMap((validator) => validator(parameters, material.thicknessMm));
  }, [validators, parameters, material.thicknessMm]);

  // Ключова метрика R-10 (docs/11 §8): який constraint блокує найчастіше.
  // Шлемо при зміні первинного constraint'а; скидаємо, коли помилок нема.
  useEffect(() => {
    const code =
      firstIssueCode(matrixIssues) ??
      firstIssueCode(profileIssues) ??
      firstIssueCode(perforationIssues) ??
      firstIssueCode(defIssues);
    if (code === undefined) {
      lastConstraintRef.current = undefined;
    } else if (code !== lastConstraintRef.current) {
      lastConstraintRef.current = code;
      track("validation_error_shown", { template: templateSlug, constraint: code });
    }
  }, [matrixIssues, profileIssues, perforationIssues, defIssues, templateSlug]);

  const exportDisabled =
    !isValid ||
    matrixIssues.length > 0 ||
    profileIssues.length > 0 ||
    perforationIssues.length > 0 ||
    defIssues.length > 0;

  return (
    <div data-testid={testId}>
      <div className="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(22rem,5fr)_8fr] lg:items-start">
        <div className="flex min-w-0 flex-col gap-4">
          <MaterialSection materials={materials} value={material} onChange={setMaterial} />
          {renderEditor({
            value: parameters,
            onChange: setParameters,
            materialCode: material.materialCode,
            thicknessMm: material.thicknessMm,
            ...(mode === "product" && product ? { visibleFields: product.userEditableFields } : {}),
          })}
          <ExportButton
            request={
              // ExportRequest — z.discriminatedUnion: parameters має точний тип
              // per template_slug. Generic T тут не вписується у union — каст
              // безпечний, бо template_slug і parameters йдуть з одного контексту
              // консумера (l-bracket-studio передає LBracketParameters з l_bracket
              // slug'ом тощо).
              {
                template_slug: templateSlug,
                parameters,
                material_code: material.materialCode,
                thickness_mm: material.thicknessMm,
              } as unknown as Parameters<typeof ExportButton>[0]["request"]
            }
            disabled={exportDisabled}
          />
        </div>

        {/*
          Модель завжди перед очима: на телефоні вона перша й липне під шапкою
          (top-14 = висота шапки), на lg+ — липка права колонка. DOM-порядок
          лишається «форма → модель», щоб Tab одразу вів у поля.
        */}
        <div
          data-testid="studio-viewport-pane"
          className="bg-bg sticky top-14 z-20 order-first -mx-4 px-4 py-2 md:-mx-6 md:px-6 lg:top-20 lg:order-none lg:mx-0 lg:px-0 lg:py-0"
        >
          {renderViewport({
            parameters: debouncedParameters,
            thicknessMm: material.thicknessMm,
          })}
        </div>
      </div>
    </div>
  );
}
