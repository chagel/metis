require "test_helper"

class ActiveStorageAccessTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  def create_upload
    post rails_direct_uploads_path, as: :json, params: {
      blob: { filename: "note.txt", byte_size: 5, checksum: Digest::MD5.base64digest("hello"), content_type: "text/plain" }
    }
  end

  test "direct uploads need a signed-in user" do
    assert_no_difference("ActiveStorage::Blob.count") { create_upload }
    assert_response :unauthorized

    sign_in User.create!(email: "uploader@example.com", password: "password123")
    assert_difference("ActiveStorage::Blob.count", 1) { create_upload }
    assert_response :success
  end

  test "file links open without a session, then expire" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("hello"), filename: "note.txt")
    link = rails_blob_path(blob)

    travel 6.days
    get link
    assert_response :redirect

    travel 2.days
    get link
    assert_response :not_found
  end
end
