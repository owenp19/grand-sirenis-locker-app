<?php
/**
 * Grand Sirenis Locker App | Exportaciones Excel para comité.
 * Archivo: private/export_excel.php
 * Requiere: composer require phpoffice/phpspreadsheet
 *
 * IMPORTANTE: este archivo NO valida la sesión por sí mismo.
 * El endpoint api.php debe autenticar y verificar is_admin() ANTES de llamar
 * gs_export_excel(). Mantenga ambas plantillas fuera de public_html.
 */
declare(strict_types=1);

use PhpOffice\PhpSpreadsheet\Cell\DataType;
use PhpOffice\PhpSpreadsheet\IOFactory;
use PhpOffice\PhpSpreadsheet\Shared\Date as ExcelDate;
use PhpOffice\PhpSpreadsheet\Spreadsheet;
use PhpOffice\PhpSpreadsheet\Worksheet\Worksheet;
use PhpOffice\PhpSpreadsheet\Writer\Xlsx;

require_once dirname(__DIR__) . '/vendor/autoload.php';

/** Convierte cualquier dato del sistema en texto literal (nunca fórmula Excel). */
function gs_excel_text(Worksheet $sheet, string $cell, mixed $value): void
{
    $sheet->setCellValueExplicit($cell, (string) ($value ?? ''), DataType::TYPE_STRING);
}

/** Fecha local de SQL, sin desplazarla por la zona horaria del visitante. */
function gs_excel_datetime(mixed $value, bool $withTime = false): ?float
{
    $s = trim((string) ($value ?? ''));
    if ($s === '') return null;
    $fmt = $withTime ? '!Y-m-d\TH:i:s' : '!Y-m-d';
    $s = $withTime ? substr(str_replace(' ', 'T', $s), 0, 19) : substr($s, 0, 10);
    $dt = \DateTimeImmutable::createFromFormat($fmt, $s, new \DateTimeZone('America/Bogota'));
    $errors = \DateTimeImmutable::getLastErrors();
    if (!$dt || (is_array($errors) && ($errors['error_count'] || $errors['warning_count']))) return null;
    return ExcelDate::dateTimeToExcel($dt);
}

/** Usa el estilo existente del modelo para las filas que superen las originales. */
function gs_excel_prepare_row(Worksheet $sheet, int $row, int $templateLastRow, string $lastColumn, float $height): void
{
    if ($row <= $templateLastRow) return;
    $sheet->duplicateStyle($sheet->getStyle('A' . $templateLastRow . ':' . $lastColumn . $templateLastRow), 'A' . $row . ':' . $lastColumn . $row);
    $sheet->getRowDimension($row)->setRowHeight($height);
}

/** Aplica AutoFilter de hoja y elimina tablas estructuradas para evitar XML incompatible en Excel. */
function gs_excel_table_range(Worksheet $sheet, string $lastColumn, int $lastRow): void
{
    $range = 'A6:' . $lastColumn . max(7, $lastRow);
    foreach ($sheet->getTableCollection() as $table) {
        $sheet->removeTableByName($table->getName());
    }
    $sheet->setAutoFilter($range);
}

/** Refresca fuentes de gráficos del modelo al ampliarse bloques o fechas. */
function gs_excel_chart_range(Worksheet $sheet, string $sourceSheet, int $oldLast, int $newLast): void
{
    foreach ($sheet->getChartCollection() as $chart) {
        $plot = $chart->getPlotArea();
        if ($plot === null) continue;
        foreach ($plot->getPlotGroup() as $group) {
            foreach (array_merge($group->getPlotCategories(), $group->getPlotValues()) as $seriesValues) {
                $formula = $seriesValues->getDataSource();
                if (!is_string($formula) || !str_contains($formula, "'" . $sourceSheet . "'!")) continue;
                $formula = preg_replace('/\\$' . $oldLast . '$/', '\\$' . $newLast, $formula);
                if (is_string($formula)) $seriesValues->setDataSource($formula);
            }
        }
    }
}

/** Escribe las líneas comunes del corte/privacidad. */
function gs_excel_update_captions(Spreadsheet $book, string $kind, int $records, string $stamp): void
{
    $summary = $book->getSheetByName('Resumen ejecutivo');
    $technical = $book->getSheetByName('Ficha técnica');
    if ($summary === null || $technical === null) throw new \RuntimeException('Plantilla: faltan hojas obligatorias.');
    gs_excel_text($summary, 'A4', 'Corte: ' . $stamp . '  •  Fuente: Grand Sirenis Locker App / MySQL');
    gs_excel_text($technical, 'C8', 'Grand Sirenis Locker App / MySQL · ' . $records . ' registros exportados.');
    gs_excel_text($technical, 'C9', 'Corte generado en el servidor: ' . $stamp . ' (America/Bogota).');
    if ($kind === 'inventory') {
        gs_excel_text($technical, 'C17', 'Instantánea de la base operativa al momento de la exportación.');
    } else {
        gs_excel_text($technical, 'C15', 'Intervalo de fechas incluido en los registros exportados.');
    }
}

/**
 * Inventario: usa directamente el resultado actual de rows_lockers($db).
 * No añade documento/teléfono a reportes del comité por minimización de datos.
 */
function gs_excel_inventory(Spreadsheet $book, array $rows, string $stamp): void
{
    $detail = $book->getSheetByName('Inventario');
    $trail = $book->getSheetByName('Trazabilidad');
    $summary = $book->getSheetByName('Resumen ejecutivo');
    $blocksSheet = $book->getSheetByName('Por bloque');
    $tech = $book->getSheetByName('Ficha técnica');
    if (!$detail || !$trail || !$summary || !$blocksSheet || !$tech) throw new \RuntimeException('Plantilla de inventario incompleta.');
    $end = max(7, 6 + count($rows));
    $byBlock = [];
    $hasDateIssues = 0;
    $missingStatuses = 0;
    $seenIds = [];
    $duplicated = 0;
    foreach ($rows as $i => $item) {
        $r = 7 + $i;
        gs_excel_prepare_row($detail, $r, 162, 'K', 30);
        gs_excel_prepare_row($trail, $r, 162, 'H', 21);
        $id = (string) ($item['id'] ?? '');
        $status = trim((string) ($item['status'] ?? ''));
        $block = trim((string) ($item['block'] ?? ''));
        $date = gs_excel_datetime($item['date'] ?? null);
        $control = 'OK';
        if ($status === '') { $control = 'Sin estado'; $missingStatuses++; }
        elseif ($status === 'Asignado' && $date === null) { $control = 'Asignado sin fecha'; $hasDateIssues++; }
        if (!empty($item['dateInvalid'])) { $control = 'Fecha inválida'; $hasDateIssues++; }
        if (isset($seenIds[$id])) { $control = 'Locker duplicado'; $duplicated++; }
        $seenIds[$id] = true;
        if ($block !== '') {
            $byBlock[$block]['total'] = ($byBlock[$block]['total'] ?? 0) + 1;
            $key = $status === '' ? 'Sin estado' : $status;
            $byBlock[$block][$key] = ($byBlock[$block][$key] ?? 0) + 1;
        }
        foreach ([
            'A'=>$id, 'B'=>$block, 'C'=>$status,
            'D'=>$item['name'] ?? '', 'E'=>$item['department'] ?? '',
            'F'=>$item['supervisor'] ?? '', 'G'=>$item['condition'] ?? '',
            'I'=>$item['deliveredBy'] ?? '', 'J'=>$item['reason'] ?? '', 'K'=>$control,
        ] as $col=>$v) gs_excel_text($detail, $col.$r, $v);
        if ($date !== null) {
            $detail->setCellValue('H'.$r, $date);
            $detail->getStyle('H'.$r)->getNumberFormat()->setFormatCode('dd/mm/yyyy');
        }
        // Campos complementarios almacenados en MySQL (no se infieren fechas inválidas).
        foreach ([
            'A'=>$id, 'C'=>$item['dateRaw'] ?? '', 'D'=>$item['originalStatus'] ?? '',
            'E'=>$item['previousOwner'] ?? '', 'F'=>$item['from'] ?? '',
            'G'=>$item['to'] ?? '', 'H'=>$item['sourceRow'] ?? '',
        ] as $col=>$v) gs_excel_text($trail, $col.$r, $v);
        if ($date !== null) {
            $trail->setCellValue('B'.$r, $date);
            $trail->getStyle('B'.$r)->getNumberFormat()->setFormatCode('dd/mm/yyyy');
        }
    }
    gs_excel_text($detail, 'A4', count($rows).' lockers exportados · Datos extraídos directamente del sistema');
    gs_excel_text($trail, 'A4', 'Fecha original y cambios históricos procedentes de los registros del sistema');
    gs_excel_text($trail, 'C6', 'Fecha origen (texto)');
    gs_excel_text($trail, 'D6', 'Estado origen');
    gs_excel_text($trail, 'H6', 'Fila de origen');
    gs_excel_table_range($detail, 'K', $end);
    gs_excel_table_range($trail, 'H', $end);

    // Indicadores y distribución: mantienen el estilo exacto del modelo.
    $a = "Inventario!\$A\$7:\$A\$".$end;
    $c = "Inventario!\$C\$7:\$C\$".$end;
    $summary->setCellValue('A8', '=COUNTA('.$a.')');
    $summary->setCellValue('D8', '=COUNTIF('.$c.',"Asignado")');
    $summary->setCellValue('G8', '=COUNTIF('.$c.',"Disponible")');
    $summary->setCellValue('J8', '=IFERROR(D8/A8,0)');
    $summary->setCellValue('A13', '=COUNTIF('.$c.',"Sin llave")');
    $summary->setCellValue('D13', '=COUNTIF('.$c.',"Ocupado")');
    $summary->setCellValue('G13', '=COUNTIF('.$c.',"Bloqueado")');
    $summary->setCellValue('J13', '=COUNTBLANK('.$c.')');
    foreach (range(20, 25) as $r) {
        $formula = $r === 25 ? '=COUNTBLANK('.$c.')' : '=COUNTIF('.$c.',A'.$r.')';
        $summary->setCellValue('B'.$r, $formula);
        $summary->setCellValue('C'.$r, '=IFERROR(B'.$r.'/$A$8,0)');
    }
    gs_excel_text($summary, 'A27', 'Sin estado: locker sin estado registrado en el sistema. Revisar antes de tomar decisiones.');
    gs_excel_text($tech, 'C10', 'Una fila por locker, con identificador de la base de datos.');
    gs_excel_text($tech, 'C12', 'Estados actuales obtenidos sin reemplazar ni inventar categorías.');
    gs_excel_text($tech, 'C13', 'Sin estado: '.$missingStatuses.' · Incidencias de fecha: '.$hasDateIssues.' · IDs duplicados: '.$duplicated.'.');

    // Bloques: desde los datos reales, sin asumir un número fijo de bloques.
    uksort($byBlock, 'strnatcmp');
    $numBlocks = count($byBlock);
    if ($numBlocks > 13) $blocksSheet->insertNewRowBefore(21, $numBlocks - 13);
    $lastBlock = max(8, 7 + $numBlocks);
    $i = 0;
    foreach ($byBlock as $block=>$stats) {
        $r = 8 + $i++;
        if ($r > 20) gs_excel_prepare_row($blocksSheet, $r, 20, 'I', 23);
        gs_excel_text($blocksSheet, 'A'.$r, $block);
        $total = (int)$stats['total'];
        $assigned = (int)($stats['Asignado'] ?? 0);
        foreach ([
            'B'=>$total,'C'=>$assigned,'D'=>(int)($stats['Disponible']??0),
            'E'=>(int)($stats['Sin llave']??0),'F'=>(int)($stats['Ocupado']??0),
            'G'=>(int)($stats['Bloqueado']??0),'H'=>(int)($stats['Sin estado']??0),
            'I'=>$total ? $assigned/$total : 0,
        ] as $col=>$v) $blocksSheet->setCellValue($col.$r, $v);
        $blocksSheet->getStyle('I'.$r)->getNumberFormat()->setFormatCode('0.0%');
    }
    // Limpiar filas de categorías vacantes del modelo; mantener el total siempre visible.
    for ($r=8+$numBlocks; $r<=20; $r++) {
        if ($r<21) foreach (range('A','I') as $col) $blocksSheet->setCellValue($col.$r, null);
    }
    $totalRow = max(21, 8 + $numBlocks);
    gs_excel_text($blocksSheet, 'A'.$totalRow, 'TOTAL');
    foreach (range('B','H') as $col) $blocksSheet->setCellValue($col.$totalRow, '=SUM('.$col.'8:'.$col.$lastBlock.')');
    $blocksSheet->setCellValue('I'.$totalRow, '=IFERROR(C'.$totalRow.'/B'.$totalRow.',0)');
    $blocksSheet->getStyle('I'.$totalRow)->getNumberFormat()->setFormatCode('0.0%');
    gs_excel_text($blocksSheet, 'A3', 'COMPARATIVO OPERATIVO  ·  '.$numBlocks.' BLOQUES');
    gs_excel_chart_range($blocksSheet, 'Por bloque', 20, $lastBlock);
}

/** Bitácora: utiliza el resultado de rows_movements($db,null), sin renumerar IDs. */
function gs_excel_movements(Spreadsheet $book, array $rows, string $stamp): void
{
    $detail = $book->getSheetByName('Bitácora');
    $daily = $book->getSheetByName('Actividad diaria');
    $summary = $book->getSheetByName('Resumen ejecutivo');
    $tech = $book->getSheetByName('Ficha técnica');
    if (!$detail || !$daily || !$summary || !$tech) throw new \RuntimeException('Plantilla de bitácora incompleta.');
    $end = max(7,6 + count($rows));
    $days = [];
    foreach ($rows as $i=>$item) {
        $r = 7+$i;
        gs_excel_prepare_row($detail, $r, 25, 'H', 43);
        $dt = gs_excel_datetime($item['at'] ?? null, true);
        gs_excel_text($detail, 'A'.$r, $item['id'] ?? '');
        gs_excel_text($detail, 'B'.$r, $item['type'] ?? '');
        gs_excel_text($detail, 'C'.$r, $item['locker'] ?? '');
        gs_excel_text($detail, 'D'.$r, $item['person'] ?? '');
        gs_excel_text($detail, 'E'.$r, $item['by'] ?? '');
        gs_excel_text($detail, 'F'.$r, $item['description'] ?? '');
        if ($dt !== null) {
            $detail->setCellValue('G'.$r, $dt);
            $detail->getStyle('G'.$r)->getNumberFormat()->setFormatCode('dd/mm/yyyy hh:mm:ss');
            $daySerial = floor($dt);
            $detail->setCellValue('H'.$r, $daySerial);
            $detail->getStyle('H'.$r)->getNumberFormat()->setFormatCode('dd/mm/yyyy');
            $days[(string)$daySerial] = $daySerial;
        } else {
            gs_excel_text($detail, 'G'.$r, $item['at'] ?? '');
        }
    }
    gs_excel_text($detail, 'A4', count($rows).' movimientos exportados · Orden original conservado');
    gs_excel_table_range($detail, 'H', $end);
    $a = "'Bitácora'!\$A\$7:\$A\$".$end;
    $b = "'Bitácora'!\$B\$7:\$B\$".$end;
    $h = "'Bitácora'!\$H\$7:\$H\$".$end;
    $summary->setCellValue('A8', '=COUNTA('.$a.')');
    $summary->setCellValue('D8', '=COUNTIF('.$b.',"Asignación")');
    $summary->setCellValue('G8', '=COUNTIF('.$b.',"Liberación")');
    $summary->setCellValue('J8', '=COUNTIF('.$b.',"Traslado")');
    foreach ([16=>'Asignación',17=>'Liberación',18=>'Traslado'] as $r=>$type) {
        gs_excel_text($summary, 'A'.$r, $type);
        $summary->setCellValue('B'.$r, '=COUNTIF('.$b.',A'.$r.')');
        $summary->setCellValue('C'.$r, '=IFERROR(B'.$r.'/$A$8,0)');
    }
    gs_excel_text($summary, 'A19', 'Otras');
    $summary->setCellValue('B19', '=MAX(0,A8-SUM(B16:B18))');
    $summary->setCellValue('C19', '=IFERROR(B19/$A$8,0)');
    $summary->getStyle('A19:C19')->applyFromArray($summary->getStyle('A18:C18')->exportArray());
    $summary->getStyle('C19')->getNumberFormat()->setFormatCode('0.0%');
    gs_excel_chart_range($summary, 'Resumen ejecutivo', 18, 19);

    // Diario: todas las fechas presentes en el reporte, nunca números inventados.
    sort($days, SORT_NUMERIC);
    $nDays=count($days);
    if ($nDays>3) $daily->insertNewRowBefore(11, $nDays-3);
    $lastDay=max(8,7+$nDays);
    $i=0;
    foreach ($days as $day) {
        $r=8+$i++;
        if ($r>10) gs_excel_prepare_row($daily, $r, 10, 'E', 23);
        $daily->setCellValue('A'.$r, (float)$day);
        $daily->getStyle('A'.$r)->getNumberFormat()->setFormatCode('dd/mm/yyyy');
        foreach (['B'=>'Asignación','C'=>'Liberación','D'=>'Traslado'] as $col=>$type) {
            $daily->setCellValue($col.$r, '=COUNTIFS('.$h.',A'.$r.','.$b.',"'.$type.'")');
        }
        $daily->setCellValue('E'.$r, '=COUNTIF('.$h.',A'.$r.')');
    }
    for ($r=8+$nDays;$r<=10;$r++) foreach (range('A','E') as $col) $daily->setCellValue($col.$r,null);
    $totRow=max(11,8+$nDays);
    gs_excel_text($daily,'A'.$totRow,'TOTAL');
    foreach (range('B','E') as $col) $daily->setCellValue($col.$totRow,'=SUM('.$col.'8:'.$col.$lastDay.')');
    gs_excel_text($daily,'A4','Agrupación por fecha de los movimientos realmente exportados desde MySQL');
    gs_excel_chart_range($daily,'Actividad diaria',10,$lastDay);
    gs_excel_text($tech,'C11','Acciones reales de la bitácora; las no clasificadas se muestran como «Otras».');
    gs_excel_text($tech,'C15','Fechas registradas en los movimientos exportados al momento del corte.');
}

/**
 * Descarga segura por streaming de un informe XLSX a partir de la plantilla sin datos.
 * Debe llamarse desde el endpoint YA autenticado y autorizado de api.php.
 *
 * @param 'inventory'|'history' $kind
 * @param array<int,array<string,mixed>> $records Resultados de rows_lockers/rows_movements
 */
function gs_export_excel(string $kind, array $records): never
{
    if (!in_array($kind, ['inventory','history'], true)) throw new \InvalidArgumentException('Exportación desconocida.');
    $templates=[
        'inventory'=>__DIR__.'/templates/gestion_lockers.xlsx',
        'history'=>__DIR__.'/templates/bitacora_movimientos.xlsx',
    ];
    $template=$templates[$kind];
    if (!is_readable($template)) throw new \RuntimeException('Falta la plantilla Excel privada.');

    // Límite explícito para no agotar recursos de hosting compartido.
    // Si el sistema crece, implementar exportación por períodos (sin recorte silencioso).
    if (count($records)>10000) throw new \RuntimeException('El informe supera 10000 registros; exporte por períodos.');
    $reader=IOFactory::createReader('Xlsx');
    $reader->setIncludeCharts(true);
    $book=$reader->load($template);
    $stamp=gs_excel_now();
    if ($kind==='inventory') gs_excel_inventory($book,$records,$stamp);
    else gs_excel_movements($book,$records,$stamp);
    gs_excel_update_captions($book,$kind,count($records),$stamp);
    $book->getProperties()->setCreator('Grand Sirenis Locker App');
    $book->getProperties()->setTitle($kind==='inventory'?'Gestión de lockers - Informe para comité':'Bitácora de movimientos - Informe para comité');
    $book->getProperties()->setDescription('Uso interno. Contiene información operativa y datos personales de acceso restringido.');

    $tmpDir=__DIR__.'/runtime';
    if (!is_dir($tmpDir) && !mkdir($tmpDir,0700,true) && !is_dir($tmpDir)) throw new \RuntimeException('Directorio privado no disponible.');
    $tmp=tempnam($tmpDir,'xlsx_');
    if ($tmp===false) throw new \RuntimeException('No es posible generar un archivo temporal privado.');
    @chmod($tmp,0600);
    try {
        $writer=new Xlsx($book);
        $writer->setIncludeCharts(true);
        $writer->setPreCalculateFormulas(true);
        $writer->save($tmp);
        $filename=($kind==='inventory'?'Grand_Sirenis_Gestion_Lockers_':'Grand_Sirenis_Bitacora_Movimientos_') . date('Y-m-d_H-i') . '.xlsx';
        if (headers_sent()) throw new \RuntimeException('Salida inesperada antes del archivo Excel.');
        header('Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
        header('Content-Disposition: attachment; filename="'.$filename.'"');
        header('Content-Length: '.filesize($tmp));
        header('Cache-Control: private, no-store, max-age=0');
        header('Pragma: no-cache');
        header('X-Content-Type-Options: nosniff');
        readfile($tmp);
    } finally {
        @unlink($tmp);
        $book->disconnectWorksheets();
    }
    exit;
}

function gs_excel_now(): string
{
    return (new \DateTimeImmutable('now',new \DateTimeZone('America/Bogota')))->format('d/m/Y H:i');
}
