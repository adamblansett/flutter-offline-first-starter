import 'package:flutter_offline_first_starter/core/errors/failures.dart';

/// A functional Result type that represents either a [Success] or a [Failure].
sealed class Result<T> {
  const Result();

  /// Creates a successful result containing [data].
  const factory Result.success(T data) = Success<T>;

  /// Creates a failed result containing [failure].
  const factory Result.failure(AppFailure failure) = Failure<T>;

  /// Returns `true` if this result represents a success.
  bool get isSuccess => this is Success<T>;

  /// Returns `true` if this result represents a failure.
  bool get isFailure => this is Failure<T>;

  /// Returns data if success, or `null` otherwise.
  T? get dataOrNull => switch (this) {
    Success<T>(data: final data) => data,
    Failure<T>() => null,
  };

  /// Returns failure if failed, or `null` otherwise.
  AppFailure? get failureOrNull => switch (this) {
    Success<T>() => null,
    Failure<T>(failure: final failure) => failure,
  };

  /// Pattern-matches over the result.
  R when<R>({
    required R Function(T data) success,
    required R Function(AppFailure failure) failure,
  }) {
    return switch (this) {
      Success<T>(data: final data) => success(data),
      Failure<T>(failure: final f) => failure(f),
    };
  }

  /// Transforms the success value if present.
  Result<R> map<R>(R Function(T data) transform) {
    return switch (this) {
      Success<T>(data: final data) => Result.success(transform(data)),
      Failure<T>(failure: final failure) => Result.failure(failure),
    };
  }
}

/// A successful [Result] containing [data].
final class Success<T> extends Result<T> {
  const Success(this.data);
  final T data;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Success<T> &&
          runtimeType == other.runtimeType &&
          data == other.data;

  @override
  int get hashCode => data.hashCode;

  @override
  String toString() => 'Result.success($data)';
}

/// A failed [Result] containing [failure].
final class Failure<T> extends Result<T> {
  const Failure(this.failure);
  final AppFailure failure;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Failure<T> &&
          runtimeType == other.runtimeType &&
          failure == other.failure;

  @override
  int get hashCode => failure.hashCode;

  @override
  String toString() => 'Result.failure($failure)';
}
