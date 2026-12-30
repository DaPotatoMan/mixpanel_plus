import 'dart:convert';

typedef Json = Map<String, dynamic>;

/// The parts of Mixpanel's HTTP API that take data, named like their paths.
enum Endpoint {
  /// Events.
  track,

  /// User profiles.
  engage,

  /// Group profiles.
  groups,
}

/// One change to a user's or a group's profile, in the form Mixpanel's API
/// takes: `{r'$set': {'plan': 'pro'}}`.
extension type const ProfileOperation._(Json json) {
  ProfileOperation.set(String property, dynamic value)
    : this._({
        r'$set': {property: value},
      });

  /// Like [ProfileOperation.set], but keeps a value that is already there.
  ProfileOperation.setOnce(String property, dynamic value)
    : this._({
        r'$set_once': {property: value},
      });

  /// Adds [amount] to a number.
  ProfileOperation.add(String property, num amount)
    : this._({
        r'$add': {property: amount},
      });

  /// Adds [value] to the end of a list.
  ProfileOperation.append(String property, dynamic value)
    : this._({
        r'$append': {property: value},
      });

  /// Adds the [values] that a list doesn't have yet.
  ProfileOperation.union(String property, List<dynamic> values)
    : this._({
        r'$union': {property: values},
      });

  /// Removes [value] from a list.
  ProfileOperation.remove(String property, dynamic value)
    : this._({
        r'$remove': {property: value},
      });

  ProfileOperation.unset(String property)
    : this._({
        r'$unset': [property],
      });

  /// Deletes the whole profile.
  const ProfileOperation.delete() : this._(const {r'$delete': <String, dynamic>{}});
}

/// Copies [data] in the form Mixpanel's API takes, so later changes by the
/// caller have no effect.
///
/// Throws a [JsonUnsupportedObjectError] if a value can't be sent. That fails
/// the call that passed it, rather than a later save or upload.
Json sendable(Json? data) =>
    jsonDecode(
          jsonEncode(
            data ?? const <String, dynamic>{},
            toEncodable: (value) => switch (value) {
              // Mixpanel's date format: UTC, without fractions or a suffix.
              DateTime() => value.toUtc().toIso8601String().substring(0, 19),
              Uri() => value.toString(),
              _ => throw JsonUnsupportedObjectError(value),
            },
          ),
        )
        as Json;
