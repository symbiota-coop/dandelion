# Atlas Search's side of a search, for the test files that check what's sent to it (test/search_test.rb,
# test/search_pipelines_test.rb), as tests' MongoDB has no Atlas Search
module AtlasSearchHelpers
  # Stands in for a model's collection: records the pipelines sent, and answers each with documents, but for the first,
  # which raises error if given one
  class CapturingCollection
    attr_reader :pipelines, :kwargs_list

    def initialize(error: nil, documents: [])
      @pipelines = []
      @kwargs_list = []
      @error = error
      @documents = documents
      @calls = 0
    end

    def aggregate(pipeline, **kwargs)
      @pipelines << pipeline
      @kwargs_list << kwargs
      @calls += 1
      raise @error if @error && @calls == 1

      @documents
    end
  end

  def operation_failure(code:, code_name:, message: 'operation exceeded time limit')
    Mongo::Error::OperationFailure.new(message, nil, code: code, code_name: code_name)
  end
end
