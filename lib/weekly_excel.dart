part of 'weekly_report.dart';

// A plain, offline XLSX. All database text is inline text, never a formula.
const _ss = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _rel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _rels = 'http://schemas.openxmlformats.org/package/2006/relationships';
const _type = 'application/vnd.openxmlformats-officedocument.spreadsheetml.';
const _columns = ['День заявки','Поставщик','Товар','Ед. цены','Ед. заказа',
  'Цена, ₸','Все заявки','Все поставки','Частота поставок','Где дешевле',
  'Лучшая цена, ₸','Заявки у них','Поставки у них','Частота у них','Условия поставщика'];
const _widths = [20,35,45,13,14,16,25,25,22,35,19,25,25,22,55];

String _esc(String s) => const HtmlEscape().convert(
  s.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'),''));

List<Object?> _cells(_Line row) {
  final p = row.item;
  final s = p.schedule;
  final a = row.other;
  return [_days[row.day],row.firm,p.name,p.unit,p.order,p.price,
    _daysText(s.orderDays),_daysText(s.deliveryDays),_frequency(s),
    row.alternative,a?.price,
    if (a != null) ...[_daysText(a.schedule.orderDays),
      _daysText(a.schedule.deliveryDays),_frequency(a.schedule)]
    else ...['','',''],s.note];
}

String _sheet(String name,List<_Line> rows) {
  final xml = StringBuffer('<worksheet xmlns="$_ss"><sheetViews><sheetView workbookViewId="0">'
    '<pane ySplit="2" topLeftCell="A3" activePane="bottomLeft" state="frozen"/>'
    '</sheetView></sheetViews><cols>');
  for (var i=0;i<_widths.length;i++) {
    xml.write('<col min="${i+1}" max="${i+1}" width="${_widths[i]}" customWidth="1"/>');
  }
  xml.write('</cols><sheetData>');
  void write(int n, List<Object?> values, bool better) {
    var height = n < 3 ? 26 : 18;
    final cells = StringBuffer();
    for (var i=0;i<values.length;i++) {
      final ref = '${String.fromCharCode(65+i)}$n';
      final v = values[i];
      final green = better && i>=9 && i<=13;
      if (v is SupplyUnitPrice) {
        cells.write('<c r="$ref" s="${green?4:2}"><v>${v.format(separator:".")}</v></c>');
      } else if (v != null) {
        final s = v.toString();
        final style = n<3 ? 1 : green ? 3 : i==0 ? 5 : 0;
        if (n>2) {
          final lines = s.split('\n').fold<int>(0,(total,t)=>total+1+(t.length/(_widths[i]*0.8)).floor());
          if (lines*16>height) height = (lines*16).clamp(18,405).toInt();
        }
        cells.write('<c r="$ref" s="$style" t="inlineStr"><is><t xml:space="preserve">${_esc(s)}</t></is></c>');
      }
    }
    xml.write('<row r="$n" ht="$height" customHeight="1">$cells</row>');
  }
  write(1,['Оптима / $name / Заявки и поставки на неделю'],false);
  write(2,_columns,false);
  for (var i=0;i<rows.length;i++) {
    write(i+3,_cells(rows[i]),rows[i].other!=null);
  }
  xml.write('</sheetData><autoFilter ref="A2:O${rows.length+2}"/>'
    '<mergeCells count="1"><mergeCell ref="A1:O1"/></mergeCells></worksheet>');
  return xml.toString();
}

List<int> _excel(Map<String,List<_Line>> sheets) {
  final book = Archive();
  void add(String path,String content) => _put(book,path,utf8.encode(content));
  add('_rels/.rels','<Relationships xmlns="$_rels"><Relationship Id="rId1" '
    'Type="$_rel/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  final types = StringBuffer('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="${_type}sheet.main+xml"/>'
    '<Override PartName="/xl/styles.xml" ContentType="${_type}styles+xml"/>');
  final workbook = StringBuffer('<workbook xmlns="$_ss" xmlns:r="$_rel"><sheets>');
  final links = StringBuffer('<Relationships xmlns="$_rels">'
    '<Relationship Id="styles" Type="$_rel/styles" Target="styles.xml"/>');
  var id=0;
  for (final e in sheets.entries) {
    id++;
    final file = 'worksheets/sheet$id.xml';
    add('xl/$file',_sheet(e.key,e.value));
    workbook.write('<sheet name="${_esc(e.key)}" sheetId="$id" r:id="rId$id"/>');
    links.write('<Relationship Id="rId$id" Type="$_rel/worksheet" Target="$file"/>');
    types.write('<Override PartName="/xl/$file" ContentType="${_type}worksheet+xml"/>');
  }
  add('[Content_Types].xml','$types</Types>');
  add('xl/workbook.xml','$workbook</sheets></workbook>');
  add('xl/_rels/workbook.xml.rels','$links</Relationships>');
  final styles = StringBuffer('<styleSheet xmlns="$_ss">'
    '<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.00##"/></numFmts>'
    '<fonts count="2"><font><sz val="10"/><name val="Calibri"/></font>'
    '<font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts>'
    '<fills count="5"><fill><patternFill patternType="none"/></fill>'
    '<fill><patternFill patternType="gray125"/></fill>');
  for (final color in ['19354A','D9F3E6','E0EEF2']) {
    styles.write('<fill><patternFill patternType="solid"><fgColor rgb="FF$color"/></patternFill></fill>');
  }
  styles.write('</fills><borders count="1"><border/></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="6">');
  for (final (font,fill,numFmt) in [(0,0,0),(1,2,0),(0,0,164),(0,3,0),(0,3,164),(0,4,0)]) {
    styles.write('<xf xfId="0" fontId="$font" fillId="$fill" numFmtId="$numFmt" borderId="0" '
      'applyFont="1" applyFill="1" applyNumberFormat="1" applyAlignment="1">'
      '<alignment vertical="center" wrapText="1"/></xf>');
  }
  add('xl/styles.xml','$styles</cellXfs><cellStyles count="1">'
    '<cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>');
  return ZipEncoder().encode(book);
}
