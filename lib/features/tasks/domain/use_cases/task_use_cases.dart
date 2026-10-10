import 'package:flutter_offline_first_starter/core/result/result.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/entities/task.dart';
import 'package:flutter_offline_first_starter/features/tasks/domain/repositories/task_repository.dart';

class GetTasksUseCase {
  const GetTasksUseCase(this._repository);
  final TaskRepository _repository;

  Stream<List<Task>> watchTasks({bool includeDeleted = false}) {
    return _repository.watchTasks(includeDeleted: includeDeleted);
  }

  Future<List<Task>> execute({bool includeDeleted = false}) {
    return _repository.getTasks(includeDeleted: includeDeleted);
  }
}

class CreateTaskUseCase {
  const CreateTaskUseCase(this._repository);
  final TaskRepository _repository;

  Future<Result<Task>> execute({required String title, String? description}) {
    return _repository.createTask(title: title, description: description);
  }
}

class UpdateTaskUseCase {
  const UpdateTaskUseCase(this._repository);
  final TaskRepository _repository;

  Future<Result<Task>> execute(Task task) {
    return _repository.updateTask(task);
  }
}

class DeleteTaskUseCase {
  const DeleteTaskUseCase(this._repository);
  final TaskRepository _repository;

  Future<Result<void>> execute(String id) {
    return _repository.deleteTask(id);
  }
}

class ResolveConflictUseCase {
  const ResolveConflictUseCase(this._repository);
  final TaskRepository _repository;

  Future<Result<void>> execute(String taskId, Task resolvedTask) {
    return _repository.resolveConflict(taskId, resolvedTask);
  }
}
