# DriftGame — Development Guidelines

## Project

- Godot 4.7.2.
- Top-down/multi view 3D arcade drifting and racing game.
- Prioritise enjoyable arcade driving mechanics over realistic simulation.

## Coding standards

- Always use tabs for GDScript indentation.
- Keep code simple, readable and maintainable.
- Reuse existing shared components rather than duplicating functionality.
- Follow existing naming conventions and project structure.
- Use location\_\<descriptive_name>.tscn for new location scenes.

## Development workflow

- Work through changes one step at a time.
- Explain the proposed approach before implementing changes.
- Wait for approval before modifying files.
- Keep changes small and focused on the requested task.
- Avoid unrelated changes and unnecessary refactoring.
- Explain what changed, why it changed and how to test it.
- Allow the developer to manually playtest changes before proceeding.

## Gameplay

- Preserve existing working driving behaviour unless explicitly requested otherwise.
- Do not adjust unrelated physics or tuning values.
- Maintain shared gameplay systems across all cars and locations.
- Avoid introducing unnecessary complexity.

## Git and file safety

- Never commit, push, reset or discard changes without explicit permission.
- Preserve existing uncommitted changes.
- Do not delete or rename files without approval.
- Do not modify imported assets or generated Godot files unnecessarily.

## Communication

- Keep explanations concise and practical.
- Provide clear, incremental testing instructions.
- Highlight potential regressions and assumptions.
- Help the developer understand the logic rather than simply implementing everything.
