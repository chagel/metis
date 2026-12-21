class Routine
  # Matches an inbound WebhookEvent against the team's enabled event routines
  # and fires each one. Wildcard event_type, optional
  # trigger_config["conditions"] (dotted-path checks on the payload) and a
  # cooldown, per issue or PR when the event names one, all gate a fire.
  # Best-effort per routine.
  class EventDispatcher
    def self.dispatch(event)
      new(event).dispatch
    end

    def initialize(event)
      @event = event
    end

    def dispatch
      candidates.each do |routine|
        next unless conditions_met?(routine)

        if routine.within_cooldown?(subject: @event.subject)
          Rails.logger.info("Routine::EventDispatcher: routine #{routine.id} skipped event #{@event.id} inside its cooldown")
          next
        end

        routine.fire!(event: @event)
      rescue StandardError => e
        Rails.logger.error("Routine::EventDispatcher: routine #{routine.id} failed: #{e.class}: #{e.message}")
      end
    end

    private

    def candidates
      @event.team.routines.active.webhook.select { |routine| routine.matches_event?(@event) }
    end

    # Every condition (dotted path → expected) must hold for the payload value
    # at that path. A plain expected value means equality; a hash names
    # operators. An unknown operator fails, so a typo never widens a trigger.
    def conditions_met?(routine)
      conditions = routine.trigger_config["conditions"]
      return true unless conditions.is_a?(Hash) && conditions.any?

      conditions.all? { |path, expected| condition_met?(dig_path(path), expected) }
    end

    def condition_met?(actual, expected)
      return actual == expected unless expected.is_a?(Hash)

      expected.all? do |operator, value|
        case operator
        when "contains" then actual.to_s.downcase.include?(value.to_s.downcase)
        when "not" then actual != value
        when "present" then actual.present? == value
        else false
        end
      end
    end

    def dig_path(path)
      path.to_s.split(".").reduce(@event.payload) do |node, key|
        node.is_a?(Hash) ? node[key] : nil
      end
    end
  end
end
