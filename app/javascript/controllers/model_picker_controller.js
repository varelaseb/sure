import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "input",
    "triggerLabel",
    "familyOption",
    "effortSection",
    "effortOption",
  ];

  static values = {
    catalog: Object,
    updateUrl: String,
  };

  connect() {
    this.selectedFamily = this.catalogValue?.selectedFamily || null;
    this.selectedTier = this.catalogValue?.selectedTier || null;
    this.pinned = Boolean(this.catalogValue?.pinned);
    this.abortController = null;
    this.#render();
  }

  disconnect() {
    this.abortController?.abort();
    this.abortController = null;
  }

  selectFamily(event) {
    const slug = event.currentTarget.dataset.familySlug;
    const family = this.#family(slug);
    if (!family) return;

    const previousModelId = this.#selectedModelId(
      this.#family(this.selectedFamily),
    );
    this.selectedFamily = slug;
    this.selectedTier = family.tiers.length > 0 ? family.defaultTier : null;
    this.pinned = true;
    this.#render();

    const nextModelId = this.#selectedModelId(family);
    if (nextModelId && nextModelId !== previousModelId) {
      this.#persistSelection(nextModelId);
    }
  }

  selectEffort(event) {
    const tier = event.currentTarget.dataset.tier;
    const family = this.#family(this.selectedFamily);
    if (!family || !family.tiers.includes(tier)) return;

    const previousModelId = this.#selectedModelId(family);
    this.selectedTier = tier;
    this.pinned = true;
    this.#render();

    const nextModelId = this.#selectedModelId(family);
    if (nextModelId && nextModelId !== previousModelId) {
      this.#persistSelection(nextModelId);
    }
  }

  #family(slug) {
    return this.catalogValue?.families?.[slug] || null;
  }

  #tierLabel(tier) {
    return this.catalogValue?.tierLabels?.[tier] || tier;
  }

  #selectedModelId(family) {
    if (!family) return "";
    if (family.tiers.length > 0 && this.selectedTier) {
      return (
        family.modelIds?.[this.selectedTier] ||
        `${family.slug}-${this.selectedTier}`
      );
    }
    return family.modelIds?.base || family.slug;
  }

  #triggerText(family) {
    if (!family) return "";
    if (family.tiers.length > 0 && this.selectedTier) {
      return `${family.label} · ${this.#tierLabel(this.selectedTier)}`;
    }
    return family.label;
  }

  #persistSelection(modelId) {
    if (!this.hasUpdateUrlValue || !this.updateUrlValue) return;

    this.abortController?.abort();
    const controller = new AbortController();
    this.abortController = controller;

    const csrfToken =
      document.querySelector('meta[name="csrf-token"]')?.content || "";

    fetch(this.updateUrlValue, {
      method: "PATCH",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        "X-CSRF-Token": csrfToken,
      },
      credentials: "same-origin",
      signal: controller.signal,
      body: JSON.stringify({ chat: { ai_model: modelId } }),
    })
      .catch((error) => {
        if (error?.name === "AbortError") return;
        // Keep the composer responsive; submitting the next message also sends ai_model.
      })
      .finally(() => {
        if (this.abortController === controller) {
          this.abortController = null;
        }
      });
  }

  #render() {
    const family = this.#family(this.selectedFamily);
    if (!family) return;

    const label = this.#triggerText(family);
    const modelId = this.#selectedModelId(family);

    for (const input of this.inputTargets) {
      input.value = this.pinned ? modelId : "";
    }

    for (const el of this.triggerLabelTargets) {
      el.textContent = label;
    }

    for (const option of this.familyOptionTargets) {
      const isSelected = option.dataset.familySlug === this.selectedFamily;
      option.setAttribute("aria-pressed", isSelected.toString());
      option.classList.toggle("bg-container-inset", isSelected);
      option.classList.toggle("font-medium", isSelected);
      option.classList.toggle("hover:bg-container-inset-hover", !isSelected);

      const check = option.querySelector("[data-model-picker-check]");
      if (check) {
        check.classList.toggle("invisible", !isSelected);
        check.classList.toggle("text-primary", isSelected);
      }
    }

    if (this.hasEffortSectionTarget) {
      this.effortSectionTarget.classList.toggle(
        "hidden",
        family.tiers.length === 0,
      );
    }

    for (const option of this.effortOptionTargets) {
      const tier = option.dataset.tier;
      const supported = family.tiers.includes(tier);
      const isActive = supported && tier === this.selectedTier;
      option.classList.toggle("hidden", !supported);
      option.classList.toggle("segmented-control__segment--active", isActive);
      option.setAttribute("aria-pressed", isActive.toString());
    }
  }
}
