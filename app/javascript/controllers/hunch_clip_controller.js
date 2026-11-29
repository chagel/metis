import { Controller } from "@hotwired/stimulus";

// A hunch's finished work previews a few lines and expands in place.
export default class extends Controller {
  static targets = ["work", "toggle"];

  connect() {
    const clipped = this.workTarget.scrollHeight > this.workTarget.clientHeight + 4;
    this.toggleTarget.hidden = !clipped;
    this.workTarget.classList.toggle("is-clipped", clipped);
  }

  toggle() {
    const open = this.element.classList.toggle("is-expanded");
    this.toggleTarget.textContent = open ? this.toggleTarget.dataset.less : this.toggleTarget.dataset.more;
  }
}
