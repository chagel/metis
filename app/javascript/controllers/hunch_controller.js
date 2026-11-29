import { Controller } from "@hotwired/stimulus";

// Dismissing a hunch swaps its action row for the reasons, so nothing jumps.
export default class extends Controller {
  dismiss() {
    this.element.classList.add("is-dismissing");
  }

  cancel() {
    this.element.classList.remove("is-dismissing");
  }
}
