module Api
  module V1
    class ChatNotificationsController < ApplicationController
      include Authenticatable
      protect_from_forgery with: :null_session
      skip_before_action :verify_authenticity_token
    
      def send_notification
        Rails.logger.info "[CHAT] 01 enter send_notification"
        Rails.logger.info "[CHAT] 02 raw params: #{params.to_unsafe_h.inspect}"
        Rails.logger.info "[CHAT] 03 current_user=#{current_user.inspect}"

        n = params[:chat_notification] || {}
        recipient_id    = n[:recipient_id]    || params[:recipient_id]
        message_body    = n[:message_body]    || params[:message_body] || "📷 Photo"
        conversation_id = n[:conversation_id] || params[:conversation_id]
        Rails.logger.info "[CHAT] 04 recipient_id=#{recipient_id.inspect} conv=#{conversation_id.inspect} body=#{message_body.inspect}"

        recipient = User.find_by(id: recipient_id)
        Rails.logger.info "[CHAT] 05 recipient=#{recipient.inspect}"
        return render(json: { success: false, error: "recipient not found" }, status: :not_found) unless recipient

        Rails.logger.info "[CHAT] 06 fcm_token.present?=#{recipient.fcm_token.present?}"
        if recipient.fcm_token.blank?
          Rails.logger.info "[CHAT] 07 no fcm_token, skipping"
          return render json: { success: true, message: "Push skipped (no token)" }
        end

        Rails.logger.info "[CHAT] 08 current_user.name=#{current_user.try(:name).inspect}"

        begin
          Rails.logger.info "[CHAT] 09 building Fcmpush client"
          client = Fcmpush.new("skoolswap-7e387")
          Rails.logger.info "[CHAT] 10 Fcmpush client ok"

          payload = {
            message: {
              token: recipient.fcm_token,
              data: {
                title: "New Message from #{current_user.try(:name) || 'Someone'}",
                body: message_body,
                conversationId: conversation_id.to_s
              },
              android: { priority: "high" }
            }
          }
          Rails.logger.info "[CHAT] 11 payload=#{payload.inspect}"

          response = client.push(payload)
          Rails.logger.info "[CHAT] 12 FCM push ok: #{response.inspect}"
          render json: { success: true, response: response.try(:json) }
        rescue => e
          Rails.logger.error "[CHAT] E1 FCM branch failed: #{e.class}: #{e.message}"
          Rails.logger.error "[CHAT] E1 backtrace:\n#{Array(e.backtrace).first(15).join("\n")}"
          render json: { success: true, message: "Push failed but skipped" }
        end
      rescue => e
        Rails.logger.error "[CHAT] E2 UNHANDLED: #{e.class}: #{e.message}"
        Rails.logger.error "[CHAT] E2 backtrace:\n#{Array(e.backtrace).first(15).join("\n")}"
        render json: { success: false, error: "internal" }, status: :ok
      end
    end
  end
end