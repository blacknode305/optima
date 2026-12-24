part of 'weekly_report.dart';

Future<Uint8List> _pdf(String branch, List<_Line> rows, ByteData regular, ByteData bold) async {
  final doc = pw.Document(theme: pw.ThemeData.withFont(
    base: pw.Font.ttf(regular), bold: pw.Font.ttf(bold)));
  final dark = PdfColor.fromHex('#19354A');
  final green = PdfColor.fromHex('#09685D');
  pw.Widget text(String value, {double size=9, bool strong=false, PdfColor? color}) =>
      pw.Text(value,style:pw.TextStyle(fontSize:size,color:color ?? dark,
          fontWeight:strong ? pw.FontWeight.bold : pw.FontWeight.normal));
  pw.Widget columns(List<pw.Widget> cells) => pw.Row(
    crossAxisAlignment:pw.CrossAxisAlignment.start,
    children:[for (var i=0;i<cells.length;i++)
      pw.Expanded(flex:const [40,7,9,12,32][i],child:cells[i])]);
  pw.Widget product(_Line line, int index) {
    final item = line.item;
    final alt = line.other;
    return pw.Container(
      color: index.isEven ? PdfColors.white : PdfColor.fromHex('#F3F7F9'),
      padding:const pw.EdgeInsets.all(3),
      child:columns([
        text(item.name),text(item.unit),text(item.order),
        text(item.price?.format() ?? '—'),
        if (alt == null) pw.SizedBox(height:1) else
          pw.Container(color:PdfColor.fromHex('#E1F5E9'),padding:const pw.EdgeInsets.all(3),
            child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
              text('Дешевле: ${alt.price!.format()} ₸',strong:true,color:green),
              text(line.alternative,size:8,strong:true,color:green),
              text('Заявки: ${_daysText(alt.schedule.orderDays)}',size:8),
              text('Поставки: ${_daysText(alt.schedule.deliveryDays)}',size:8),
              text(_frequency(alt.schedule),size:8),
            ])),
      ]));
  }
  final sections = <int,Map<int,List<_Line>>>{};
  for (final row in rows) {
    final firms = sections.putIfAbsent(row.day, () => {});
    firms.putIfAbsent(row.item.firm?.id ?? -1, () => []).add(row);
  }
  if (sections.isEmpty) sections[0] = {};
  for (final entry in sections.entries) {
    final day = entry.key;
    final title = day == 0 ? 'Нет заявок' : day < 8 ? 'Заявки / ${_days[day]}' : _days[day];
    doc.addPage(pw.MultiPage(
      pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(24),maxPages:1000,
      header:(context) => pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
        pw.Row(mainAxisAlignment:pw.MainAxisAlignment.spaceBetween,children:[
          text('ОПТИМА / ${branch.toUpperCase()}',strong:true,color:green,size:11),
          text('Стр. ${context.pageNumber}'),
        ]),
        pw.SizedBox(height:6),
        pw.Anchor(name:'day$day-${context.pageNumber}',child:text(title,size:16,strong:true)),
        pw.SizedBox(height:6),
        pw.Container(color:dark,padding:const pw.EdgeInsets.all(4),
          child:columns([for (final t in ['Товар','Ед.','Заказ','Цена, ₸','Где дешевле и когда привезут'])
            text(t,color:PdfColors.white,strong:true,size:8)])),
      ]),
      footer:(context) => pw.Padding(padding:const pw.EdgeInsets.only(top:6),
        child:text('Цена за единицу из графы «Ед.». Прочерк означает, что данных нет.',size:8)),
      build:(context) => [
        pw.Outline(name:'section$day',title:title,level:0,child:pw.SizedBox(height:1)),
        for (final group in entry.value.values)
          pw.Table(columnWidths:const {0:pw.FlexColumnWidth()},children:[
            pw.TableRow(repeat:true, children:[
              pw.Container(color:PdfColor.fromHex(day<8?'#E0EEF2':'#FAEBD5'),
                padding:const pw.EdgeInsets.all(5),
                child:pw.Column(crossAxisAlignment:pw.CrossAxisAlignment.start,children:[
                  text(group.first.firm,strong:true,size:10),
                  text('Заявки: ${_daysText(group.first.item.schedule.orderDays)}       '
                    'Поставки: ${_daysText(group.first.item.schedule.deliveryDays)}       '
                    '${_frequency(group.first.item.schedule)}',strong:true,color:green),
                  if (group.first.item.schedule.note.trim().isNotEmpty)
                    text(group.first.item.schedule.note.trim(),size:8),
                ]))
            ]),
            for (var i=0;i<group.length;i++) pw.TableRow(children:[product(group[i],i)]),
          ]),
      ]));
  }
  return doc.save();
}
