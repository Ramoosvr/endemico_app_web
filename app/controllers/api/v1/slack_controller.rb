module Api
  module V1
    # Slack Events API (Request URL: /api/v1/slack/events). No API token:
    # Slack signs each request with the app's Signing Secret instead.
    class SlackController < ActionController::API
      def events
        body = request.raw_post.to_s
        unless SlackBot.valid_signature?(body: body,
                                         timestamp: request.headers["X-Slack-Request-Timestamp"],
                                         signature: request.headers["X-Slack-Signature"])
          return head :unauthorized
        end

        payload = JSON.parse(body) rescue {}
        case payload["type"]
        when "url_verification"
          render plain: payload["challenge"].to_s
        when "event_callback"
          event = payload["event"] || {}
          # Slack retries when we are slow; each event is answered once.
          fresh = Rails.cache.write("slack-event:#{payload['event_id']}", true, unless_exist: true, expires_in: 1.hour)
          SlackBot.handle_mention_later(event) if event["type"] == "app_mention" && fresh && request.headers["X-Slack-Retry-Num"].blank?
          head :ok
        else
          head :ok
        end
      end

      # Interactivity de ROZ (Request URL: /api/v1/slack/interactions): las
      # casillas de "Por pedir" y los botones para autorizar un corte. Slack quiere respuesta en 3 s, así que se
      # contesta ya y la lista se actualiza en segundo plano.
      def interactions
        body = request.raw_post.to_s
        unless Roz.valid_signature?(body: body,
                                    timestamp: request.headers["X-Slack-Request-Timestamp"],
                                    signature: request.headers["X-Slack-Signature"])
          return head :unauthorized
        end

        payload = JSON.parse(params[:payload].to_s) rescue {}
        if payload["type"] == "block_actions"
          Thread.new do
            Rails.application.executor.wrap { CorteBot.handles?(payload) ? CorteBot.handle_interaction(payload) : Roz.handle_interaction(payload) }
          rescue StandardError => e
            Rails.logger.error("[roz] interaction #{e.class}: #{e.message}")
          end
        end
        head :ok
      end
    end
  end
end
