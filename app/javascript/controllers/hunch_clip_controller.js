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
      if (clipped) this.toggle();
      this.element.scrollIntoView({ block: "center" });
    }
  }

  // The clipped preview opens on click, but not over a link or a text selection.
  expand(event) {
    if (this.element.classList.contains("is-expanded") || !this.workTarget.classList.contains("is-clipped")) return;
    if (event.target.closest("a") || window.getSelection().toString()) return;
    this.toggle();
  }

  toggle() {
    const open = this.element.classList.toggle("is-expanded");
    this.toggleTarget.textContent = open ? this.toggleTarget.dataset.less : this.toggleTarget.dataset.more;
  }
}
