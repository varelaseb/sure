import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "input",
    "triggerLabel",
    "familyOption",
    "effortSection",
    "effortOption",
    "dialog",
    "providerFilter",
    "familyCard",
  ];

  static values = {
    catalog: Object,
  };

  connect() {
    this.selectedFamily = this.catalogValue?.selectedFamily || null;
    this.selectedTier = this.catalogValue?.selectedTier || null;
    this.activeProvider = "all";
    this.#render();
  }

  selectFamily(event) {
    const slug = event.currentTarget.dataset.familySlug;
    const family = this.#family(slug);
    if (!family) return;

    this.selectedFamily = slug;
    this.selectedTier = family.tiers.length > 0 ? family.defaultTier : null;
    this.#render();
  }

  selectEffort(event) {
    const tier = event.currentTarget.dataset.tier;
    const cardSlug = event.currentTarget.dataset.familySlug;
    if (cardSlug && this.#family(cardSlug)) {
      this.selectedFamily = cardSlug;
    }

    const family = this.#family(this.selectedFamily);
    if (!family || !family.tiers.includes(tier)) return;

    this.selectedTier = tier;
    this.#render();
  }

  openDialog() {
    if (this.hasDialogTarget && !this.dialogTarget.open) {
      this.dialogTarget.showModal();
    }
  }

  filterProvider(event) {
    this.activeProvider = event.currentTarget.dataset.provider || "all";
    this.#renderProviderFilter();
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

  #render() {
    const family = this.#family(this.selectedFamily);
    if (!family) return;

    const label = this.#triggerText(family);
    const modelId = this.#selectedModelId(family);

    for (const input of this.inputTargets) {
      input.value = modelId;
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

    for (const card of this.familyCardTargets) {
      const isSelected = card.dataset.familySlug === this.selectedFamily;
      card.classList.toggle("border-primary", isSelected);
      card.classList.toggle("bg-container-inset", isSelected);
      card.classList.toggle("border-tertiary", !isSelected);
      card.classList.toggle("bg-surface", !isSelected);
    }

    if (this.hasEffortSectionTarget) {
      this.effortSectionTarget.classList.toggle(
        "hidden",
        family.tiers.length === 0,
      );
    }

    for (const option of this.effortOptionTargets) {
      const cardSlug = option.dataset.familySlug;
      const tier = option.dataset.tier;

      if (cardSlug) {
        const isActive =
          cardSlug === this.selectedFamily && tier === this.selectedTier;
        option.classList.toggle("segmented-control__segment--active", isActive);
        option.setAttribute("aria-pressed", isActive.toString());
      } else {
        const supported = family.tiers.includes(tier);
        const isActive = supported && tier === this.selectedTier;
        option.classList.toggle("hidden", !supported);
        option.classList.toggle("segmented-control__segment--active", isActive);
        option.setAttribute("aria-pressed", isActive.toString());
      }
    }

    this.#renderProviderFilter();
  }

  #renderProviderFilter() {
    for (const button of this.providerFilterTargets) {
      const isActive = button.dataset.provider === this.activeProvider;
      button.classList.toggle("segmented-control__segment--active", isActive);
      button.setAttribute("aria-pressed", isActive.toString());
    }

    for (const card of this.familyCardTargets) {
      const visible =
        this.activeProvider === "all" ||
        card.dataset.provider === this.activeProvider;
      card.classList.toggle("hidden", !visible);
    }
  }
}
