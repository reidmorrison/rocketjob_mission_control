module RocketJobMissionControl
  module JobSanitizer
    CATEGORIES_FIELDS = %i[id name format format_options schema validate_rows skip_unknown slice_size columns].freeze

    # The category fields whose blank value means their default, nil, such as no `schema` or `format_options`, so that
    # blanking them clears a value that was set.
    CLEARABLE_CATEGORY_FIELDS = %i[schema format_options validate_rows].freeze

    # The param that the job and Dirmon entry forms post each kind of category in, by the property that holds those
    # categories, with their class.
    CATEGORY_PARAMS = {
      input_categories:  [:input_categories_attributes, RocketJob::Category::Input],
      output_categories: [:output_categories_attributes, RocketJob::Category::Output]
    }.freeze

    # A category that a form posted, see .posted_categories: the property that holds it, such as :input_categories,
    # its class, its name, and the names of its fields that the form posted.
    PostedCategory = Struct.new(:property, :category_class, :name, :fields)

    # Returns [Hash] the permissible params for the specified job class, after sanitizing.
    # Parameters
    #   properties [Hash]
    #     Parameters to extract the values from.
    #
    #   job_class [RocketJob::Job]
    #     Job class from which the user editable fields and types will be retrieved. Without a job class, such as for a
    #     Dirmon entry whose job class name names no class, or one that is not a job, such as String, no properties are
    #     permitted, and the model's own validation says why.
    #
    #   target [ActiveModel::Base]
    #     Model to set the errors on.
    #
    #   nil_blank [Boolean]
    #     true: Nil out blank fields.
    #     false: Do not return blank fields.
    #     Default: true
    def self.sanitize(properties, job_class, target, nil_blank = true)
      permissible_params = {}
      return permissible_params unless job_class.respond_to?(:user_editable_fields)

      job_class.user_editable_fields.each do |field_name|
        next unless (value = properties[field_name])

        field = job_class.fields[field_name.to_s]
        next unless field&.type

        case field.type.name
        when "String", "Symbol", "Mongoid::StringifiedSymbol"
          value = value.gsub("\r\n", "\n")
        when "Hash"
          begin
            value = value.blank? ? nil : JSON.parse(value)
          rescue JSON::ParserError => e
            target.errors.add(:properties, e.message)
            value = nil
          end
        when "Array"
          # remove blank entries from rails converted arrays when using multi-select input
          value.presence&.reject!(&:empty?)
        end

        if value.blank? && !value.is_a?(Hash)
          permissible_params[field_name] = nil if nil_blank
        else
          permissible_params[field_name] = value
        end
      end

      CATEGORY_PARAMS.each_pair do |property, (param, category_class)|
        next unless properties.key?(param)

        categories = sanitize_categories(properties[param], category_class, nil_blank, target)
        permissible_params[property] = categories unless categories == [{}]
      end

      permissible_params
    end

    # Returns [Array<Symbol>] the user editable fields of the supplied job class that the supplied properties of a form
    # post, see .sanitize, also those posted blank, which .sanitize can leave out.
    def self.posted_fields(properties, job_class)
      job_class.user_editable_fields.select { |field_name| properties.key?(field_name) }
    end

    # Returns [Array<PostedCategory>] each category that the supplied properties of a form post, see .sanitize, with
    # the names of its fields that the form posted, see CATEGORIES_FIELDS, also those posted blank, which .sanitize can
    # leave out.
    def self.posted_categories(properties)
      CATEGORY_PARAMS.flat_map do |property, (param, category_class)|
        next [] unless properties.key?(param)

        properties[param].each_pair.map do |_, category|
          fields = (CATEGORIES_FIELDS - %i[id name]).select { |key| category.key?(key) }
          PostedCategory.new(property, category_class, (category[:name].presence || "main").to_s, fields)
        end
      end
    end

    # Returns [Array<Hash>] the permissible properties of each category of the supplied category class, see .sanitize
    # for `nil_blank`, which only applies to the CLEARABLE_CATEGORY_FIELDS, and `target`, which gets the error of a
    # schema or of format options that are not valid JSON.
    #
    # Each value is converted by its field in the category class, such as a Boolean or an Integer rather than the text
    # that the form posts, since a Dirmon entry saves its properties as they are given.
    def self.sanitize_categories(properties, category_class, nil_blank = true, target = nil)
      categories = []

      properties.each_pair do |_, category|
        hash = {}
        CATEGORIES_FIELDS.each do |key|
          next unless category.key?(key)

          value = category[key]
          # A multi-select posts a blank entry, so that it is posted even with nothing selected.
          value = value.compact_blank if key == :columns && value.is_a?(Array)
          if value.blank?
            hash[key] = nil if nil_blank && CLEARABLE_CATEGORY_FIELDS.include?(key)
            next
          end

          case key
          when :format_options
            value = sanitize_format_options(value, target)
            next if value.nil?
          when :schema
            value = sanitize_schema(value, target)
            next if value.nil?
          end
          field     = category_class.fields[key.to_s]
          hash[key] = field ? field.mongoize(value) : value
        end
        categories << hash
      end

      categories
    end

    # Returns [Hash|String] the schema of a category as its form gives it, see RocketJob::Category::Base#schema: the
    # JSON of a schema, which is parsed, or the path or url of the JSON file that holds it.
    # Returns nil, and adds the error to the supplied target, when the JSON is not valid, so that the schema is not
    # changed.
    def self.sanitize_schema(value, target)
      text = value.strip
      return text unless text.start_with?("{")

      JSON.parse(text)
    rescue JSON::ParserError => e
      target&.errors&.add(:properties, "Schema is not valid JSON: #{e.message}")
      nil
    end

    # Returns [Hash] the format options of a category as its form gives them, the JSON of a Hash, see
    # RocketJob::Category::Base#format_options.
    # Returns nil, and adds the error to the supplied target, when the JSON is not valid, or is not that of a Hash,
    # such as `[1]` or `null`, which the category's Hash field would save as nil, so that the format options are not
    # changed.
    def self.sanitize_format_options(value, target)
      format_options = JSON.parse(value)
      return format_options if format_options.is_a?(Hash)

      target&.errors&.add(:properties, "Format options are not a JSON object.")
      nil
    rescue JSON::ParserError => e
      target&.errors&.add(:properties, "Format options are not valid JSON: #{e.message}")
      nil
    end
  end
end
