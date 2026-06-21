import 'dart:async';

import 'package:app_platform/app_platform.dart';
import 'package:client/models.dart';
import 'package:client/my_interactive_viewer.dart';
import 'package:client/remote_connection.dart';
import 'package:client/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_app_platform/widgets/dialogs.dart';
import 'package:flutter_app_platform/widgets/simple_tile.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:format/format.dart';
import 'package:reactive_forms/reactive_forms.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initAppState();
  state = getState();
  var saving = false;
  state.updates().listen(
    (event) async {
      if (saving) return;
      saving = true;
      print("saving state...");
      await saveState(state.serialize());
      print("saved state!");
      saving = false;
    },
  );
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const MyHomePage(),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage>
    with SingleTickerProviderStateMixin {
  RemoteDatabase db = RemoteDatabase();
  late TabController _tabController;
  Timer? _routineTimer;
  Timer? _routineStartTimer;
  int? _lastFiredHour;
  int? _lastFiredMinute;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() => setState(() {}));
    _startRoutineScheduler();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _routineTimer?.cancel();
    _routineStartTimer?.cancel();
    super.dispose();
  }

  void _startRoutineScheduler() {
    final now = DateTime.now(); // always local time — never .toUtc()
    _checkAndFireRoutines(now);

    final nextMinute = DateTime(now.year, now.month, now.day, now.hour, now.minute)
        .add(const Duration(minutes: 1));

    _routineStartTimer = Timer(nextMinute.difference(now), () {
      if (!mounted) return;
      _checkAndFireRoutines(DateTime.now());
      _routineTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) _checkAndFireRoutines(DateTime.now());
      });
    });
  }

  void _checkAndFireRoutines(DateTime now) {
    // Guard against double-firing in the same minute
    if (_lastFiredHour == now.hour && _lastFiredMinute == now.minute) return;
    _lastFiredHour = now.hour;
    _lastFiredMinute = now.minute;

    for (final routine in state.routines.list) {
      final parts = routine.time.value.split(':');
      if (parts.length == 2) {
        final routineHour = int.tryParse(parts[0]);
        final routineMinute = int.tryParse(parts[1]);
        if (routineHour == now.hour && routineMinute == now.minute) {
          _executeRoutine(routine);
        }
      }
    }
  }

  void _executeRoutine(RoutineModel routine) async {
    try {
      final args = routine.args.list.map((e) => e.value).toList();
      await db.run_command(routine.commandName.value, args);
    } catch (_) {
      // Silently fail when not connected
    }
  }

  Future<void> _showAddRoutineDialog(BuildContext outerContext) async {
    String name = '';
    CommandModel? selectedCommand;
    TimeOfDay selectedTime = TimeOfDay.now();
    List<TextEditingController> argControllers = [];
    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: outerContext,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Add Routine'),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      decoration: const InputDecoration(labelText: 'Name'),
                      onChanged: (v) => name = v,
                      validator: (v) =>
                          (v == null || v.isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<CommandModel>(
                      hint: const Text('Select command'),
                      value: selectedCommand,
                      items: state.commands.list
                          .map((cmd) => DropdownMenuItem(
                                value: cmd,
                                child: Text(cmd.name.value),
                              ))
                          .toList(),
                      onChanged: (cmd) {
                        setDialogState(() {
                          selectedCommand = cmd;
                          argControllers = List.generate(
                            cmd?.regexes.list.length ?? 0,
                            (_) => TextEditingController(),
                          );
                        });
                      },
                      validator: (v) => v == null ? 'Required' : null,
                    ),
                    if (selectedCommand != null) ...[
                      const SizedBox(height: 8),
                      for (var i = 0;
                          i < selectedCommand!.regexes.list.length;
                          i++)
                        TextFormField(
                          controller: argControllers[i],
                          decoration: InputDecoration(
                            labelText:
                                selectedCommand!.regexes.list[i].name.value,
                          ),
                          validator: (v) {
                            final regex =
                                selectedCommand!.regexes.list[i].regex.value;
                            if (v == null || !RegExp(regex).hasMatch(v)) {
                              return 'Invalid format';
                            }
                            return null;
                          },
                        ),
                    ],
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () async {
                        final t = await showTimePicker(
                          context: context,
                          initialTime: selectedTime,
                          builder: (context, child) => MediaQuery(
                            data: MediaQuery.of(context)
                                .copyWith(alwaysUse24HourFormat: true),
                            child: child!,
                          ),
                        );
                        if (t != null) {
                          setDialogState(() => selectedTime = t);
                        }
                      },
                      child: InputDecorator(
                        decoration:
                            const InputDecoration(labelText: 'Time (24h)'),
                        child: Text(
                          '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () {
                  if (!formKey.currentState!.validate()) return;
                  // Store time as "H:mm" — parsed numerically on trigger
                  final timeStr =
                      '${selectedTime.hour}:${selectedTime.minute.toString().padLeft(2, '0')}';
                  final args = argControllers.map((c) => c.text).toList();
                  final routine = RoutineModel.Type.create({
                    'name': name,
                    'commandName': selectedCommand!.name.value,
                    'time': timeStr,
                    'args': args,
                  });
                  state.routines.add(routine);
                  Navigator.pop(context);
                },
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: 'Commands'),
            Tab(text: 'Routines'),
          ],
        ),
      ),
      floatingActionButton: _tabController.index == 1
          ? FloatingActionButton(
              onPressed: () => _showAddRoutineDialog(context),
              child: const Icon(Icons.add),
            )
          : null,
      body: Column(
        children: [
          Expanded(
            flex: 2,
            child: TabBarView(
              controller: _tabController,
              children: [
                // Commands tab
                StreamBuilder(
                  stream: state.commands.updates(),
                  builder: (context, snapshot) {
                    return ListView.builder(
                      itemBuilder: (context, index) {
                        var command = state.commands.list[index];
                        return StreamBuilder(
                            initialData: db.connectionValue,
                            stream: db.connectionInfo,
                            builder: (context, snapshot) {
                              return SimpleCardTile(
                                title: command.name.value,
                                subtitle: format(
                                  command.template.value,
                                  command.regexes.list
                                      .map(
                                        (e) => "<${e.name.value}>",
                                      )
                                      .toList(),
                                ),
                                onTap: snapshot.data == null
                                    ? null
                                    : () async {
                                        var args = await showCreateModelDialog(
                                          context,
                                          StateModelType(
                                            "Command args",
                                            [
                                              for (var arg
                                                  in command.regexes.list)
                                                StateFieldType(
                                                  arg.name.value,
                                                  stringType,
                                                  validators: [
                                                    Validators.pattern(
                                                        arg.regex.value),
                                                  ],
                                                )
                                            ],
                                          ),
                                          buttonText: "Run!",
                                        );
                                        if (args != null && context.mounted) {
                                          var output = await db.run_command(
                                            command.name.value,
                                            args.fields
                                                .map(
                                                  (e) =>
                                                      (e as StatePrimitive<
                                                              String>)
                                                          .value,
                                                )
                                                .toList(),
                                          );
                                          if (context.mounted) {
                                            await showAlertDialog(
                                              context,
                                              "Command completed!",
                                              contentPadding:
                                                  EdgeInsets.all(4),
                                              content: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Text(
                                                    "output: ",
                                                  ),
                                                  Container(
                                                    decoration: BoxDecoration(
                                                      color: Colors.white,
                                                      border: Border.all(
                                                        color: Colors.grey,
                                                      ),
                                                    ),
                                                    child: ConstrainedBox(
                                                      constraints:
                                                          const BoxConstraints(
                                                        maxHeight: 300,
                                                        minHeight: 150,
                                                      ),
                                                      child: MyInteractiveViewer(
                                                        boundaryMargin:
                                                            const EdgeInsets
                                                                .all(
                                                          double.infinity,
                                                        ),
                                                        minScale: 0.1,
                                                        constrained: (
                                                          vertical: false,
                                                          horizontal: false,
                                                        ),
                                                        child: Container(
                                                          decoration:
                                                              BoxDecoration(
                                                            border: Border.all(
                                                              color:
                                                                  Colors.black,
                                                            ),
                                                            color: Colors.white,
                                                          ),
                                                          child: HighlightView(
                                                            "${output.output}\n",
                                                            language: "bash",
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  Text(
                                                    "time: ${output.time.toStringAsPrecision(2)} seconds",
                                                  ),
                                                ],
                                              ),
                                            );
                                          }
                                        }
                                      },
                              );
                            });
                      },
                      itemCount: state.commands.list.length,
                    );
                  },
                ),
                // Routines tab
                StreamBuilder(
                  stream: state.routines.updates(),
                  builder: (context, snapshot) {
                    if (state.routines.list.isEmpty) {
                      return const Center(
                          child: Text('No routines. Tap + to add one.'));
                    }
                    return ListView.builder(
                      itemCount: state.routines.list.length,
                      itemBuilder: (context, index) {
                        final routine = state.routines.list[index];
                        return ListTile(
                          title: Text(routine.name.value),
                          subtitle: Text(
                              '${routine.commandName.value} at ${routine.time.value}'),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete),
                            onPressed: () {
                              final newList = [...state.routines.list];
                              newList.removeAt(index);
                              state.routines.set(newList);
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ),
          StreamBuilder(
              initialData: db.connectionValue,
              stream: db.connectionInfo,
              builder: (context, snapshot) {
                var connectionUrl = snapshot.data;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: FilledButton(
                        onPressed: () async {
                          var address = await showTextFieldDialog(
                            context,
                            "Connect to server",
                            "enter an ip address",
                            choices: state.addresses.list
                                .map(
                                  (e) => e.value,
                                )
                                .toList(),
                          );
                          if (address == null || !context.mounted) return;

                          // Regular expression to match "ip:port" pattern
                          RegExp regex = RegExp(
                              r'(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}):(\d{1,5})');

                          // Find the first match in the text
                          Match? match = regex.firstMatch(address);
                          if (match != null) {
                            var ip = match.group(1);
                            var port = match.group(2);
                            await showAlertDialog(context, "got ip $ip",
                                subtitle: "port: $port");

                            await db.connect("ws://$ip:$port");
                            var addr = "$ip:$port";
                            if (!state.addresses.list
                                .map((e) => e.value)
                                .contains(addr)) {
                              state.addresses.add(stringType.create(addr));
                            }
                            var commands = await db.get_commands();
                            state.commands.set(commands);
                          } else {
                            showAlertDialog(context, "Invalid address!",
                                subtitle:
                                    "address '$address' is invalid");
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              connectionUrl == null ? Colors.red : Colors.green,
                        ),
                        child: Text(
                          connectionUrl == null
                              ? "Disconnected!"
                              : "Connected! ($connectionUrl)",
                        ),
                      ),
                    ),
                  ],
                );
              }),
        ],
      ),
    );
  }
}
