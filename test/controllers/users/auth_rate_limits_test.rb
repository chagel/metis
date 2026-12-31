require "test_helper"

class Users::AuthRateLimitsTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email: "limited@example.com", password: "password123")
    @store = ActiveSupport::Cache::MemoryStore.new
  end

  # The test cache is a null store, which never counts.
  def counting
    store = @store
    Rails.cache.define_singleton_method(:increment) { |*args, **options| store.increment(*args, **options) }
    yield
  ensure
    Rails.cache.singleton_class.remove_method(:increment)
  end

  def sign_in_with(password)
    post user_session_path, params: { user: { email: @user.email, password: password } }
  end

  def request_reset(email)
    post user_password_path, params: { user: { email: email } }
  end

  test "the right password signs in" do
    counting { sign_in_with("password123") }
    assert_redirected_to root_path
  end

  test "past the sign-in limit even the right password is refused" do
    counting do
      10.times { sign_in_with("wrong-password") }
      assert_response :unprocessable_content

      sign_in_with("password123")
      assert_redirected_to new_user_session_path
      assert_equal I18n.t("flash.users.rate_limited"), flash[:alert]
    end

    get root_path
    assert_redirected_to new_user_session_path
  end

  test "resets are limited per email, known or not" do
    counting do
      [ @user.email, "nobody@example.com" ].each do |email|
        3.times { request_reset(email) }
        assert_redirected_to new_user_session_path

        request_reset(email.upcase)
        assert_redirected_to new_user_password_path
      end
    end
  end

  test "resets are limited per IP across emails" do
    counting do
      10.times { |i| request_reset("user#{i}@example.com") }
      assert_redirected_to new_user_session_path

      request_reset("user10@example.com")
      assert_redirected_to new_user_password_path
    end
  end

  test "a reset answers the same whether or not the account exists" do
    answers = [ @user.email, "nobody@example.com" ].map do |email|
      request_reset(email)
      [ response.status, response.location, flash[:notice] ]
    end

    assert_equal 1, answers.uniq.size
    assert @user.reload.reset_password_token
  end
end
