import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

Future<DateTime?> showAdaptiveDatePicker(
  BuildContext context, {
  DateTime? initialDateTime,
  bool useCalendar = false,
}) async {
  final initial = initialDateTime ?? DateTime.now();
  var date = DateTime(initial.year, initial.month, initial.day);
  final DateTime? result;
  if (!useCalendar && Theme.of(context).platform == TargetPlatform.iOS) {
    result = await showModalBottomSheet<DateTime>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(date),
                child: Text(MaterialLocalizations.of(context).okButtonLabel),
              ),
            ),
            Flexible(
              child: SizedBox(
                height: 216,
                child: CupertinoDatePicker(
                  mode: CupertinoDatePickerMode.date,
                  initialDateTime: date,
                  dateOrder: DatePickerDateOrder.ymd,
                  maximumYear: 9999,
                  onDateTimeChanged: (value) => date = value,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  } else {
    result = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(1),
      lastDate: DateTime(9999, 12, 31),
    );
  }
  // Metadata contains timestamps. Editing a calendar day must preserve its time and UTC flag.
  return result == null ? null : initial.copyWith(year: result.year, month: result.month, day: result.day);
}
