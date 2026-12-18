# frozen_string_literal: true

module RedmineMcp
  # Custom field values of one kind of record (projects, users) as the list
  # tools show and filter them. Only fields core lets the caller see are used:
  # a hidden field is treated exactly like a missing one, so an answer cannot
  # confirm that it exists.
  #
  # Extended by a module that defines field_class, customized_type, table and
  # noun.
  module CustomFieldQueries
    def filter_schema(hint)
      {
        'type' => 'array',
        'description' => "Only #{noun}s whose custom field has one of the given values, each naming the " \
                         "field by id or name. Several entries are combined with AND. #{hint}",
        'items' => {
          'type' => 'object',
          'properties' => {
            'id' => { 'type' => 'integer', 'description' => 'Custom field id.' },
            'name' => { 'type' => 'string', 'description' => 'Custom field name.' },
            'value' => { 'type' => %w[string array], 'items' => { 'type' => 'string' },
                         'description' => 'The value to match, or several, any of which matches. ' \
                                          "An empty string matches #{noun}s where the field is not set." }
          },
          'required' => %w[value],
          'additionalProperties' => false
        }
      }.freeze
    end

    # Not record.visible_custom_field_values: only some models take the viewer
    # there, and a user's takes none. For these fields core's rule has no
    # project in it: marked visible, or the viewer is an administrator.
    def values(record, user)
      shown = record.custom_field_values.select { |value| value.custom_field.visible_by?(nil, user) }
      shown.map { |value| { id: value.custom_field_id, name: value.custom_field.name, value: value.value } }
    end

    # Narrows +scope+ to the records matching every entry.
    def filter(scope, entries, user)
      Array(entries).inject(scope) do |narrowed, entry|
        field = find_field(entry, user)
        wanted = Array(entry['value']).map { |value| stored_value(field, value.to_s) }.uniq
        narrowed.where(match_condition(field, wanted))
      end
    end

    private

    def find_field(entry, user)
      id = entry['id']
      name = entry['name'].presence
      raise ToolError, 'Each custom field entry needs exactly one of id or name' if id.nil? == name.nil?

      visible = field_class.visible(user)
      field = id.nil? ? visible.find_by(name: name.to_s) : visible.find_by(id: id.to_i)
      field || raise(ToolError, "No #{noun} custom field #{(id || name).inspect}")
    end

    # Callers may send the label they see; core stores the option value (an id
    # for enumeration, user and version fields).
    def stored_value(field, value)
      options = field.possible_values_options
      return value if options.none?(Array) || options.any? { |_label, stored| stored.to_s == value }

      matches = options.select { |label, _stored| label.to_s == value }
      matches.one? ? matches.first.last.to_s : value
    end

    def match_condition(field, wanted)
      matching = CustomValue.where(customized_type: customized_type, custom_field_id: field.id)
      set = matching.where(value: wanted - ['']).select(:customized_id)
      return ["#{table}.id IN (?)", set] unless wanted.include?('')

      # Not set: no row at all, or a blank one.
      filled = matching.where.not(value: [nil, '']).select(:customized_id)
      ["#{table}.id IN (?) OR #{table}.id NOT IN (?)", set, filled]
    end
  end
end
