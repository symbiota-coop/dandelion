require File.expand_path("#{File.dirname(__FILE__)}/test_config.rb")

# OpenRouter.chat against OpenRouter's answers, faked at its HTTP request (api_post): what it asks again and what not
class OpenRouterTest < ActiveSupport::TestCase
  # Answers each chat request with the next of responses (the last one again once they run out), counting requests
  def with_answers(*responses)
    requests = 0
    fake = Module.new do
      define_method(:api_post) do |_endpoint, _payload, **|
        requests += 1
        status, body = responses[[requests, responses.length].min - 1]
        Faraday::Response.new(status: status, body: body, response_headers: {})
      end
    end
    OpenRouter.prepend(fake)
    yield -> { requests }
  ensure
    fake.send(:remove_method, :api_post)
  end

  def answer(content)
    [200, { 'choices' => [{ 'message' => { 'content' => content } }] }]
  end

  REFUSAL = [403, { 'error' => { 'message' => 'Gemini blocked the request: OTHER', 'code' => 403,
                                 'metadata' => { 'error_type' => 'content_policy_violation' } } }].freeze

  test 'a refusal is not asked again' do
    with_answers(REFUSAL, answer('yoga, beach')) do |requests|
      assert_nil OpenRouter.chat('Tags for psilocybin close to totnes')
      assert_equal 1, requests.call
    end
  end

  test 'an empty answer is asked again, up to three times' do
    with_answers(answer(nil), answer('yoga, beach')) do |requests|
      assert_equal 'yoga, beach', OpenRouter.chat('Tags for sunrise yoga')
      assert_equal 2, requests.call
    end
    with_answers(answer(nil)) do |requests|
      assert_nil OpenRouter.chat('Tags for sunrise yoga')
      assert_equal 3, requests.call
    end
  end

  test 'an answer is not asked again' do
    with_answers(answer('yoga, beach')) do |requests|
      assert_equal 'yoga, beach', OpenRouter.chat('Tags for sunrise yoga')
      assert_equal 1, requests.call
    end
  end
end
