module Mongoid
  module OptimisticLocking
    module Operations

      def insert(options = {})
        return super unless optimistic_locking?
        increment_lock_version { super }
      end

      def update_document(options = {})
        return super unless optimistic_locking?
        return super unless valid?
        return super unless persisted?

        current_version = self[LockVersion::LOCKING_FIELD].to_i

        # Atomically claim the next version. If another process already
        # incremented the version this returns nil → stale.
        result = collection(_root).find(
          '_id'          => _root._id,
          '_lock_version' => current_version
        ).find_one_and_update(
          { '$inc' => { '_lock_version' => 1 } },
          return_document: :after,
          projection: { '_lock_version' => 1 }
        )

        raise Mongoid::Errors::StaleDocument.new('update', self) if result.nil?

        # Sync the in-memory version to what the DB now holds, then let
        # Mongoid's normal update_document write all the field changes.
        # The selector will match on the new version we just claimed.
        self[LockVersion::LOCKING_FIELD] = result['_lock_version']
        set_lock_version_for_selector do
          super
        end
      end

      def remove(options = {})
        return super unless optimistic_locking? && persisted?
        existing = _reload
        if existing.present? && existing['_lock_version'] &&
           existing['_lock_version'].to_i > _lock_version.to_i
          raise Mongoid::Errors::StaleDocument.new('destroy', self)
        end
        super
      end

      def atomic_selector
        result = super
        if optimistic_locking? && lock_version_for_selector
          result['_lock_version'] = lock_version_for_selector
        end
        result
      end

    end
  end
end
