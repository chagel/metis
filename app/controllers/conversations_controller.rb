class ConversationsController < ApplicationController
  include Composing

  layout "chat"

  SEARCH_PAGE_SIZE = 20
  SEARCH_MIN_LENGTH = 2
  HOME_HUNCHES = 3

  before_action :set_conversation, only: %i[cancel archive unarchive star unstar update share unshare toggle_visibility]
  before_action :set_sidebar, only: %i[index show archived]

  def index
    @hunch = ready_hunch(params[:hunch])
    respond_to do |format|
      format.html do
        next if @hunch

        @home_hunches = home_hunches
        @promotion = Autonomy.promotable(current_user, current_team).first
      end
      # Gated on :page so Turbo Drive form redirects don't get the scroll stream.
      format.turbo_stream if params[:page].present?
    end
  end

  # Phase 1 searches titles only; encrypted message content stays untouched.
  def search
    set_sidebar_params
    @query = params[:q].to_s.strip
    relation = @query.length < SEARCH_MIN_LENGTH ? Conversation.none : searchable_conversations
    @search_pagy, @search_results = pagy(:countless, relation, limit: SEARCH_PAGE_SIZE)

    respond_to do |format|
      format.html { render layout: false }
      format.turbo_stream if params[:page].present?
    end
  end

  def create
    hunch = ready_hunch(params[:hunch_id])
    content = [ hunch&.prompt, composed_content.presence ].compact.join("\n\n")
    uploads = composed_uploads

    if content.blank? && uploads.empty?
      return render_composer_error(nil, t("flash.composer.blank_new"))
    end
    if (error = upload_error(uploads))
      return render_composer_error(nil, error)
    end

    conversation = current_user.conversations.create!(
      team: current_team, settings: chat_settings, visibility: composed_visibility
    )
    start_turn(conversation, content, uploads)
    hunch&.use!
    redirect_to conversation
  end

  # Own conversations open normally; a teammate's team-visible conversation
  # opens read-only (same chat view, no composer). The public share link is
  # a separate door (shared_conversations#show). Mutating actions still go
  # through the owner-scoped set_conversation, so read-only here can't be
  # escalated.
  # A workflow-run conversation opens on the run timeline by default;
  # ?view=chat swaps in the raw chat.
  def show
    @conversation = current_user.conversations.find_by(id: params[:id]) ||
                    current_team.conversations.visibility_team.find(params[:id])
    @read_only = @conversation.user_id != current_user.id
    @workflow_run = @conversation.workflow_run
    return render :run if @workflow_run && params[:view] != "chat"

    @messages = @conversation.messages.includes(:sender).chronological
  end

  # PATCH /conversations/:id — title-only rename. Driven by the
  # conversation-title Stimulus controller.
  def update
    title = params[:title].to_s.strip
    return head(:unprocessable_entity) if title.blank?

    @conversation.update!(title: title)
    @conversation.broadcast_title_change!
    head :ok
  end

  def cancel
    @conversation.request_cancel!
    head :no_content
  end

  def archived
    @archived_conversations = current_user.conversations.for_team(current_team).archived.recent
  end

  def archive
    @conversation.archive!
    flash[:notice] = t("flash.conversations.archive.notice")
    flash[:undo_archive_id] = @conversation.id # consumed by the toast Undo
    redirect_to root_path
  end

  def unarchive
    @conversation.unarchive!
    flash[:notice] = t("flash.conversations.unarchive.notice")
    redirect_to @conversation
  end

  def star
    @conversation.star!
    respond_with_panel "conversations/star"
  end

  def unstar
    @conversation.unstar!
    respond_with_panel "conversations/star"
  end

  def share
    @conversation.generate_share_token!
    respond_with_panel "conversations/share"
  end

  def unshare
    @conversation.revoke_share!
    respond_with_panel "conversations/share"
  end

  # Flip in-app team visibility — separate from the public share link.
  def toggle_visibility
    @conversation.update!(visibility: @conversation.visibility_team? ? :personal : :team)
    @conversation.broadcast_team_tab_dot! if @conversation.visibility_team? && !@conversation.team.personal?
    respond_with_panel "conversations/share"
  end

  private

  def ready_hunch(id)
    hunches.ready.find_by(id: id) if id.present?
  end

  def home_hunches = hunches.ready.best_first.includes(:direction, :source_memory).limit(HOME_HUNCHES)

  def hunches = Hunch.for(current_user, current_team)

  def searchable_conversations
    sidebar_kind_scope(search_scope(@sidebar_filter), @sidebar_kind)
      .title_matching(@query)
      .includes(:workflow_run, :project, :routine, user: { avatar_attachment: :blob })
  end

  def set_conversation
    @conversation = current_user.conversations.find(params[:id])
  end

  # The star/share toggles re-render their inline header panel over Turbo,
  # or fall back to a full-page redirect — back to wherever the toggle was
  # pressed (the Sharing page revokes with a plain form and relies on this).
  def respond_with_panel(partial)
    respond_to do |format|
      format.turbo_stream { render partial }
      format.html { redirect_back fallback_location: @conversation }
    end
  end
end
