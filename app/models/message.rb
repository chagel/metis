class Message < ApplicationRecord
  enum :role, { user: 0, assistant: 1, tool: 2, system: 3 }
  enum :streaming_status, { pending: 0, streaming: 1, done: 2, errored: 3, canceled: 4 }
  # Workflow timeline records render as markers, not chat bubbles:
  # step_prompt (engine-injected instruction), local_report (a delegated
  # step's outcome), review (a gate decision), handoff (a run Metis spun
  # off from this chat).
  enum :kind, { chat: 0, step_prompt: 1, local_report: 2, review: 3, handoff: 4, routine_prompt: 5 }

  belongs_to :conversation, touch: true
  # The human behind a user message (composer or gate reviewer); nil on
  # assistant rows, engine prompts, and rows predating the column.
  belongs_to :sender, class_name: "User", optional: true

  # Composer uploads. Images also go inline via pi's vision protocol; every
  # upload is staged into workspace/uploads/ (see Agent::Adapters::Pi).
  has_many_attached :images
  has_many_attached :files

  # Files the agent published this turn — populated by ChatJob from the
  # runtime, never the user.
  has_many_attached :artifacts

  encrypts :content
  encrypts :reasoning
  encrypts :correction_note

  ALLOWED_IMAGE_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
  ALLOWED_FILE_TYPES = %w[
    application/pdf
    text/plain text/csv text/markdown
    application/json application/xml text/xml
  ].freeze
  ALLOWED_CONTENT_TYPES = (ALLOWED_IMAGE_TYPES + ALLOWED_FILE_TYPES).freeze
  MAX_UPLOAD_SIZE = 10.megabytes

  scope :chronological, -> { order(:created_at) }
  # The messages a blob is attached to as an :artifacts attachment — the
  # gate for artifact preview/share: a leaked signed_id for some other
  # blob (a user upload, an avatar) must not resolve.
  scope :owning_artifact_blob, ->(blob) {
    joins(:artifacts_attachments).where(active_storage_attachments: { blob_id: blob.id, name: "artifacts" })
  }
  # Messages in conversations the user authored and can still act in —
  # the share-management gate: authorship must not outlive team membership.
  scope :owned_by, ->(user) {
    joins(:conversation).where(conversations: { user_id: user.id, team_id: user.team_ids })
  }
  scope :conversational, -> { where(role: %i[user assistant]) }
  scope :replies_of, ->(user, team) { assistant.joins(:conversation).where(conversations: { user_id: user.id, team_id: team.id }) }
  # Replies to a routine's own prompt, not to a person following up in its chat.
  scope :routine_replies, -> {
    assistant.where(<<~SQL.squish, user: roles[:user], routine_prompt: kinds[:routine_prompt])
      (SELECT prompts.kind FROM messages prompts
       WHERE prompts.conversation_id = messages.conversation_id AND prompts.role = :user AND prompts.id < messages.id
       ORDER BY prompts.id DESC LIMIT 1) = :routine_prompt
    SQL
  }
  scope :applying_memories, -> { where("cardinality(messages.applied_memory_ids) > 0") }
  # An in-flight turn: the assistant message still pending or streaming.
  scope :inflight, -> { assistant.where(streaming_status: %i[pending streaming]) }
  scope :settled, -> { assistant.where.not(streaming_status: %i[pending streaming]) }

  # Generate the title the moment the user's message lands — in parallel
  # with the (possibly slow) assistant reply — so the conversation never
  # sits at "Untitled" for the length of the turn. The user message alone
  # is enough context; generate_title_async! is idempotent and respects a
  # user rename, so firing on every user turn is harmless.
  after_commit :enqueue_title_generation, on: :create
  after_create_commit -> { conversation.broadcast_sidebar_refresh }, if: -> { assistant? && (pending? || streaming?) }
  after_update_commit -> { conversation.broadcast_sidebar_refresh }, if: -> { assistant? && saved_change_to_streaming_status? && !pending? && !streaming? }

  def attachments?
    images.attached? || files.attached?
  end

  def artifacts?
    artifacts.attached?
  end

  # End-to-end turn duration in seconds; nil until the turn finishes.
  def duration
    return unless started_at && finished_at

    finished_at - started_at
  end

  private

  def enqueue_title_generation
    return unless user? && chat?
    conversation.generate_title_async!
  end
end
