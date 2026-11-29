import { Controller } from "@hotwired/stimulus";

// A hunch's finished work previews a few lines and expands in place; a
// focused hunch (linked from the home page) opens expanded, scrolled into view.
export default class extends Controller {
  static targets = ["work", "toggle"];
  static values = { focus: Boolean };

  connect() {
    const clipped = this.workTarget.scrollHeight > this.workTarget.clientHeight + 4;
    this.toggleTarget.hidden = !clipped;
    this.workTarget.classList.toggle("is-clipped", clipped);
    if (this.focusValue) {
      this.toggleTarget.textContent = this.toggleTarget.dataset.less;
      this.element.scrollIntoView({ block: "center" });
    }
  }

  toggle() {
    const open = this.element.classList.toggle("is-expanded");
    this.toggleTarget.textContent = open ? this.toggleTarget.dataset.less : this.toggleTarget.dataset.more;
  }
}
