module AutonomiesHelper
  def kind_label(kind) = t("decisions.kinds.#{kind}")
  def level_label(level) = t("decisions.levels.#{level}")
  def kind_key(kind) = kind.tr(".", "_")

  def answer_button(autonomy, answer, primary: false, label: t("autonomies.answers.#{answer}"))
    button_to label, public_send(:"#{answer}_autonomy_path", autonomy),
              class: "btn btn-#{primary ? "primary" : "ghost"} btn-sm", form: { data: { turbo_frame: "_top" } }
  end
end
