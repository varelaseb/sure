# Rollout policy for the "What's new" release highlight popup.
#
# The popup is keyed to the exact deployed release tag (Sure.version), so it
# can never show or mark notes for a release the user is not actually running.
module ReleaseHighlights
  class << self
    # Which releases are worth highlighting.
    #
    # None: the popup stays off and the user menu's What's new link is the way
    # to read release notes. Return true (or `!version.prerelease?`) to bring
    # the popup back; nothing else needs to change.
    def eligible?(version)
      false
    end

    # Tag of the deployed release the user has not seen yet, or nil when the
    # highlight should not be offered.
    def pending_tag_for(user)
      return unless user

      version = Sure.version
      return unless eligible?(version)

      tag = version.to_release_tag
      tag unless user.release_seen?(tag)
    rescue ArgumentError
      # Unparseable local version (e.g. "n/a: <sha>") - nothing to highlight.
      nil
    end
  end
end
