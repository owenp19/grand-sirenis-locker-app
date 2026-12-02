<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/private/bootstrap.php';
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$resource = (string) ($_GET['resource'] ?? 'bootstrap');

//Comprobación de disponibilidad: no requiere sesión ni datos privados.
//ping = PHP; health = PHP + MySQL (SELECT 1).
if ($method === 'GET' && $resource === 'ping') {
    respond(['ok'=>true, 'php'=>true, 'serverTime'=>date(DATE_ATOM)]);
}
if ($method === 'GET' && $resource === 'health') {
    try {
        $pdo = db();
        $ok = $pdo->query('SELECT 1')->fetchColumn() !== false;
        respond(['ok'=>$ok, 'php'=>true, 'database'=>$ok]);
    } catch (Throwable $e) {
        error_log('Health check error: ' . $e->getMessage());
        respond(['ok'=>false, 'php'=>true, 'database'=>false]);
    }
}

$user = require_login(true);
$isAdmin = is_admin();
$canOffboarding = can_manage_offboarding();
header('Cache-Control: no-store, private');

function rows_lockers(PDO $db): array {
    $q = $db->query("SELECT id, block_no AS block, locker_no AS number, status,
      COALESCE(person_name,'') AS name, COALESCE(department,'') AS department,
      COALESCE(supervisor,'') AS supervisor, COALESCE(condition_label,'') AS `condition`,
      COALESCE(CAST(assigned_date AS CHAR),'') AS date,
      COALESCE(source_date_raw,'') AS dateRaw, date_invalid AS dateInvalid,
      COALESCE(delivered_by,'') AS deliveredBy, COALESCE(change_from,'') AS `from`,
      COALESCE(change_to,'') AS `to`, COALESCE(previous_owner,'') AS previousOwner,
      COALESCE(reason,'') AS reason, COALESCE(original_status,'') AS originalStatus,
      source_row AS sourceRow
      FROM lockers ORDER BY block_no, locker_no");
    return $q->fetchAll();
}
function rows_movements(PDO $db, ?int $limit = 20, int $offset = 0): array {
    // Paginación con parámetros preparados: nunca concatenar VALUES del cliente en SQL.
    // Las exportaciones completas siguen usando rows_movements_all().
    $max = $limit === null ? 50000 : min(max(1, $limit), 50000);
    $offset = max(0, $offset);
    $sql = "SELECT id, action_name AS type, locker_id AS locker,
       COALESCE(person_name,'') AS person, actor_name AS `by`, detail AS description,
       DATE_FORMAT(created_at,'%Y-%m-%dT%H:%i:%s') AS at
       FROM movements ORDER BY id DESC LIMIT ?";
    $params = [$max];
    if ($offset > 0) { $sql .= ' OFFSET ?'; $params[] = $offset; }
    $q = $db->prepare($sql);
    $q->execute($params);
    return $q->fetchAll();
}

function rows_movements_all(PDO $db): array {
    // Trae todos los movimientos para exportación (máx. 50000).
    $q = $db->query("SELECT id, action_name AS type, locker_id AS locker,
       COALESCE(person_name,'') AS person, actor_name AS `by`, detail AS description,
       DATE_FORMAT(created_at,'%Y-%m-%dT%H:%i:%s') AS at
       FROM movements ORDER BY id DESC LIMIT 50000");
    return $q->fetchAll();
}
function movement_stats(PDO $db): array {
    $total = (int) $db->query('SELECT COUNT(*) FROM movements')->fetchColumn();
    $q = $db->query("SELECT DATE(created_at) AS d, COUNT(*) AS c FROM movements WHERE created_at >= (CURDATE() - INTERVAL 59 DAY) GROUP BY DATE(created_at)");
    $byDate = [];
    foreach ($q->fetchAll() as $r) { $byDate[(string) $r['d']] = (int) $r['c']; }
    $base = (new DateTimeImmutable('now', new DateTimeZone('America/Bogota')))->setTime(12, 0, 0);
    $ranges = [];
    foreach ([7, 14, 30] as $days) {
        $series = [];
        $current = 0;
        for ($i = $days - 1; $i >= 0; $i--) {
            $d = $base->sub(new DateInterval('P' . $i . 'D'))->format('Y-m-d');
            $c = $byDate[$d] ?? 0;
            $series[] = ['date' => $d, 'count' => $c];
            $current += $c;
        }
        $previous = 0;
        for ($i = $days * 2 - 1; $i >= $days; $i--) {
            $d = $base->sub(new DateInterval('P' . $i . 'D'))->format('Y-m-d');
            $previous += $byDate[$d] ?? 0;
        }
        $ranges[(string) $days] = ['series' => $series, 'total' => $current, 'previousTotal' => $previous];
    }
    return ['total' => $total, 'ranges' => $ranges];
}
function sanitize_snapshot(mixed $v): mixed {
    if (!is_array($v)) return $v;
    $allowed = ['id','block_no','locker_no','status','person_name','department','condition_label','assigned_date','previous_owner','reason','change_from','change_to','original_status','source','target'];
    $isList = array_is_list($v);
    $out = [];
    foreach ($v as $k => $val) {
        if (!$isList) {
            $key = is_string($k) ? strtolower($k) : $k;
            if (!in_array($key, $allowed, true)) continue;
        }
        $out[$k] = is_array($val) ? sanitize_snapshot($val) : $val;
    }
    return $out;
}
function get_lock(PDO $db, string $id): ?array {
    $q = $db->prepare('SELECT * FROM lockers WHERE id=? FOR UPDATE');
    $q->execute([$id]);
    return $q->fetch() ?: null;
}
function need_locker(?array $row, string $message = 'No encontramos ese locker.'): array {
    if (!$row) fail($message, 404);
    return $row;
}
function status_allowed(string $s, array $allowed): string {
    if (!in_array($s, $allowed, true)) fail('Selecciona un estado válido.');
    return $s;
}
function save_movement(PDO $db, array $user, string $type, string $locker, string $person, string $description, mixed $before, mixed $after): void {
    $before = sanitize_snapshot($before);
    $after = sanitize_snapshot($after);
    $q = $db->prepare('INSERT INTO movements (action_name,locker_id,person_name,actor_id,actor_name,detail,snapshot_before,snapshot_after) VALUES (?,?,?,?,?,?,?,?)');
    $q->execute([
        $type, $locker, $person, $user['id'], $user['name'], $description,
        json_encode($before,JSON_UNESCAPED_UNICODE|JSON_INVALID_UTF8_SUBSTITUTE),
        json_encode($after,JSON_UNESCAPED_UNICODE|JSON_INVALID_UTF8_SUBSTITUTE)
    ]);
}
function operator_name(array $data, array $user): string {
    // Identidad desde la sesión validada (no se confía en datos del cliente).
    // Se prefiere el nombre real del usuario almacenado en BD,
    // caído en caso de no disponerlo, pero nunca se usa el valor enviado por el cliente.
    $n = $user['name'] ?? '';
    return $n !== '' ? $n : (($user['username'] ?? ''));
}

function normalize_name(string $s): string {
    $s = mb_strtolower(trim((string) $s), 'UTF-8');
    if (class_exists('Normalizer')) {
        $s = Normalizer::normalize($s, Normalizer::FORM_D);
        $s = preg_replace('/\p{Mn}/u', '', $s);
    } else {
        $s = strtr($s, 'áéíóúàèìòùâêîôûäëïöüñ', 'aeiouaeiouaeiouaeioun');
    }
    return preg_replace('/\s+/', '', $s);
}
// Busca titulares reales de lockers (nunca en la tabla users). Agrupa por titular para que el
// administrador seleccione explícitamente en caso de homónimos. Nunca libera por coincidencia parcial.
function search_former_collaborators(PDO $db, string $query): array {
    $norm = normalize_name($query);
    if ($norm === '') return [];
    $q = $db->prepare("SELECT person_name, COALESCE(department,'') AS department, COALESCE(document,'') AS document,
      GROUP_CONCAT(id ORDER BY id) AS locker_ids, COUNT(*) AS locker_count
      FROM lockers
      WHERE person_name IS NOT NULL AND TRIM(person_name) <> '' AND status IN ('Asignado','Ocupado','Revisión')
      GROUP BY person_name, COALESCE(department,''), COALESCE(document,'')");
    $q->execute();
    $rows = $q->fetchAll(PDO::FETCH_ASSOC);
    $out = [];
    foreach ($rows as $r) {
        $name = (string) ($r['person_name'] ?? '');
        if ($name === '' || strpos(normalize_name($name), $norm) === false) continue;
        $document = (string) ($r['document'] ?? '');
        $out[] = [
            'display_name' => $name,
            'department' => (string) ($r['department'] ?? ''),
            'document' => $document,
            'document_hint' => $document !== '' ? '•••' . mb_substr($document, -4) : '',
            // Los IDs son VARCHAR (p. ej. "1-02"): se conservan como cadenas.
            'locker_ids' => array_values(array_filter(explode(',', (string) ($r['locker_ids'] ?? '')), static fn($v) => $v !== '')),
            'locker_count' => (int) ($r['locker_count'] ?? 0),
        ];
    }
    usort($out, fn($a, $b) => strcmp($a['display_name'], $b['display_name']) ?: strcmp($a['department'], $b['department']) ?: strcmp($a['document'], $b['document']));
    return array_slice($out, 0, 20);
}

function get_lockers_by_person(PDO $db, string $person, string $department = '', string $document = ''): array {
    $q = $db->prepare("SELECT id, block_no, locker_no, status, person_name,
      COALESCE(department,'') AS department, COALESCE(document,'') AS document,
      COALESCE(CAST(assigned_date AS CHAR),'') AS assigned_date
      FROM lockers WHERE person_name = :person AND status IN ('Asignado','Ocupado','Revisión')
      ORDER BY block_no, locker_no");
    $q->execute([':person' => $person]);
    $rows = $q->fetchAll(PDO::FETCH_ASSOC);
    // Departamento y documento son parte de la identidad: evita mezclar homónimos.
    return array_values(array_filter($rows, static fn(array $r): bool =>
        (string) $r['department'] === $department && (string) $r['document'] === $document));
}

function process_offboarding(PDO $db, array $user, array $lockerIds, string $reason, string $outcome, ?string $date, string $notes, ?string $person = null, string $department = '', string $document = ''): array {
    // 1. Permiso offboarding.manage leído de MySQL (no confiar solo en la sesión).
    //    Revalidado aquí también para defender el endpoint aunque se llame desde otra ruta.
    if (!can_manage_offboarding()) fail('No tiene permiso para realizar esta operación.', 403);
    // 2. Sanear y validar IDs: cadenas alfanuméricas (p. ej. "1-02"), únicas, lista no vacía.
    $ids = [];
    foreach ($lockerIds as $rawId) {
        $i = (string) $rawId;
        if ($i !== '' && preg_match('/^[A-Za-z0-9.\-]{1,12}$/', $i) && !in_array($i, $ids, true)) $ids[] = $i;
    }
    if (empty($ids)) fail('No hay lockers válidos seleccionados.', 400);
    if ($reason === '') fail('Debe indicar un motivo de salida.', 400);
    $outcome = status_allowed($outcome, ['Disponible','Sin llave','Dañado','Bloqueado']);
    // 3. Iniciar transacción ANTES de bloquear los registros.
    $db->beginTransaction();
    try {
        // 4. Bloquear los registros mediante SELECT FOR UPDATE con placeholders válidos.
        $placeholders = implode(',', array_fill(0, count($ids), '?'));
        $locked = $db->prepare("SELECT id, block_no, locker_no, status, person_name, COALESCE(department,'') AS department, COALESCE(document,'') AS document FROM lockers WHERE id IN ($placeholders) FOR UPDATE");
        $locked->execute($ids);
        $rows = $locked->fetchAll(PDO::FETCH_ASSOC);
        if (count($rows) !== count($ids)) fail('No se pudo bloquear algún locker.', 409);
        // 5. Procesar cada locker dentro de la transacción, verificando estado y titular.
        $by = $user['name'] ?? '';
        $finalOutcome = $outcome === '' ? 'Disponible' : $outcome;
        $finalDate = ($date !== null && $date !== '') ? $date : date('Y-m-d');
        $releasedCount = 0;
        $alreadyAvailableCount = 0;
        $errorCount = 0;
        $errorLockers = [];
        $notProcessed = [];
        $releasedLockers = [];
        $movementDescriptions = [];
        foreach ($rows as $l) {
            $lid = $l['id'];
            $actualPerson = (string) ($l['person_name'] ?? '');
            if ($l['status'] === 'Disponible') {
                $alreadyAvailableCount++;
                $notProcessed[] = "Locker $lid: ya estaba disponible";
                continue;
            }
            $incident = null;
            if (!in_array($l['status'], ['Asignado', 'Ocupado', 'Revisión'], true)) $incident = "estado {$l['status']}";
            // Nunca liberar por coincidencia parcial: titular, departamento y documento deben coincidir.
            elseif ($person !== null && $actualPerson !== $person) $incident = 'titular no coincide';
            elseif ((string) ($l['department'] ?? '') !== $department || (string) ($l['document'] ?? '') !== $document) $incident = 'departamento/documento no coinciden';
            if ($incident !== null) {
                $detail = "Locker $lid: $incident";
                $errorLockers[] = $detail;
                $notProcessed[] = $detail;
                $errorCount++;
                continue;
            }
            // Snapshot previo sin documento ni teléfono: no se copian datos personales al historial.
            $before = ['status'=>$l['status'],'person_name'=>$l['person_name'],'department'=>$l['department']];
            $reasonFinal = $reason . ' (' . $finalDate . '). ' . $notes;
            // previous_owner conserva el titular; se limpian todos los datos personales del locker.
            $db->prepare('UPDATE lockers SET status=?, previous_owner=?, person_name=NULL, document=NULL, phone=NULL, department=NULL, supervisor=NULL, condition_label=NULL, assigned_date=NULL, delivered_by=NULL, reason=?, change_from=NULL, change_to=NULL, date_invalid=0 WHERE id=?')
                ->execute([$finalOutcome, $actualPerson, $reasonFinal, $lid]);
            $after = get_lock($db, $lid);
            // Movimiento de liberación (historial conservado).
            $movDetail = "$actualPerson: $reason · liberación $finalDate · $finalOutcome. Responsable: $by. $notes";
            save_movement($db, $user, 'Liberación', $lid, $actualPerson, $movDetail, $before, $after);
            $releasedCount++;
            $movementDescriptions[] = $lid . ': ' . $movDetail;
            $releasedLockers[] = $lid . ': ' . $finalOutcome;
        }
        // 6. Confirmar la transacción.
        $db->commit();
        $message = "Operación completada: $releasedCount lockers liberados, $alreadyAvailableCount ya estaban disponibles";
        if ($errorCount > 0) {
            $message .= ", $errorCount error(es): " . implode(', ', $errorLockers);
        }
        return [
            'ok'=>true, 'message'=>$message, 'released'=>$releasedCount,
            'alreadyAvailable'=>$alreadyAvailableCount, 'errors'=>$errorCount, 'lockers'=>$movementDescriptions,
            'report'=>[
                'person'=>(string) $person, 'department'=>$department, 'date'=>$finalDate, 'by'=>$by,
                'found'=>count($ids), 'released'=>$releasedCount, 'notProcessed'=>count($notProcessed),
                'releasedLockers'=>$releasedLockers, 'notProcessedDetails'=>$notProcessed, 'errorMessages'=>$errorLockers,
            ],
        ];
    } catch (Throwable $e) {
        if ($db->inTransaction()) $db->rollBack();
        error_log('Offboarding transaction error: ' . $e->getMessage());
        fail('No se pudo completar la operación de salida. Se realizó rollback.', 500);
    }
}
function do_action(PDO $db, array $user, string $action, array $d): array {
    $db->beginTransaction();
    try {
        $by = operator_name($d, $user);
        $notes = field($d,'notes',1500);
        $certData = null;
        if ($action === 'assign') {
            $id = field($d,'locker',12);
            if ($id === 'auto') {
                $r=$db->query("SELECT * FROM lockers WHERE status='Disponible' AND (person_name IS NULL OR TRIM(person_name)='') ORDER BY block_no,locker_no LIMIT 1 FOR UPDATE");
                $l=$r->fetch();
            } else $l=get_lock($db,$id);
            $l=need_locker($l, 'No hay lockers libres para asignar.');
            if ($l['status'] !== 'Disponible' || trim((string)$l['person_name']) !== '') fail('Ese locker ya no está disponible.',409);
            $name=field($d,'name',160,true); $dept=field($d,'department',120,true);
            $supervisor=field($d,'supervisor',160);
            $condition=status_allowed(field($d,'condition',30), ['Bueno','Regular','Malo']);
            $date=valid_date(field($d,'date',10,true),true);
            $document=field($d,'document',30,true);
            $phone=field($d,'phone',30,true);
            $sql='UPDATE lockers SET status=?,person_name=?,department=?,supervisor=?,condition_label=?,assigned_date=?,delivered_by=?,reason=?,document=?,phone=?,change_from=NULL,change_to=NULL,date_invalid=0 WHERE id=?';
            $db->prepare($sql)->execute(['Asignado',$name,$dept,$supervisor,$condition,$date,$by,$notes,$document,$phone,$l['id']]);
            $after=get_lock($db,$l['id']);
            save_movement($db,$user,'Asignación',$l['id'],$name,"Entregado a $name ($dept) por $by. $notes",$l,$after);
            $message="Locker {$l['id']} asignado correctamente.";
            // Preparar certData para el acta (identificado por el locker asignado, nunca por el último global)
            $year = $date ? date('Y', strtotime($date)) : date('Y');
            $certData = [
                'locker_id' => $l['id'],
                'locker_number' => $l['locker_no'],
                'block_number' => $l['block_no'],
                'student_name' => $name,
                'document' => $document,
                'phone' => $phone,
                'department' => $dept,
                'supervisor' => $supervisor,
                'assignment_year' => $year,
                'assignment_date' => $date ?? date('d/m/Y'),
                'assigned_by' => $by,
            ];
        } elseif ($action === 'release') {
            $id=field($d,'locker',12,true); $l=need_locker(get_lock($db,$id));
            if ($l['status']!=='Asignado') fail('Este locker ya no está asignado.',409);
            $reason=status_allowed(field($d,'reason',40,true), ['Salida del hotel','Renuncia','Fin de contrato','Cambio de locker','Otro']);
            $outcome=status_allowed(field($d,'outcome',20,true), ['Disponible','Sin llave','Dañado','Bloqueado']);
            $date=valid_date(field($d,'date',10,true),true);
            $name=(string) $l['person_name'];
            $db->prepare("UPDATE lockers SET status=?,previous_owner=?,person_name=NULL,document=NULL,phone=NULL,department=NULL,supervisor=NULL,condition_label=NULL,assigned_date=NULL,delivered_by=NULL,reason=?,change_from=NULL,change_to=NULL,date_invalid=0 WHERE id=?")
                ->execute([$outcome,$name,"$reason ($date). $notes",$id]);
            $after=get_lock($db,$id);
            save_movement($db,$user,'Liberación',$id,$name,"$name: $reason · devolución $date · $outcome. Responsable: $by. $notes",$l,$after);
            $message="Locker $id liberado. Estado final: $outcome.";
        } elseif ($action === 'transfer') {
            $src=field($d,'source',12,true); $dst=field($d,'target',12,true);
            if ($src===$dst) fail('Selecciona dos lockers diferentes.');
            // Bloqueo ordenado para reducir interbloqueos al trabajar con varios usuarios.
            $ids=[$src,$dst];sort($ids,SORT_STRING);
            $a=get_lock($db,$ids[0]);$b=get_lock($db,$ids[1]);
            $rows=[$ids[0]=>$a,$ids[1]=>$b];$from=need_locker($rows[$src]);$to=need_locker($rows[$dst]);
            if ($from['status']!=='Asignado' || $to['status']!=='Disponible' || trim((string)$to['person_name'])!=='') fail('Verifica que el origen esté asignado y el destino libre.',409);
            $outcome=status_allowed(field($d,'oldOutcome',20,true), ['Disponible','Sin llave','Dañado','Bloqueado']);
            $date=valid_date(field($d,'date',10,true),true);
            $person=(string)$from['person_name'];
            $db->prepare("UPDATE lockers SET status='Asignado',person_name=?,document=?,phone=?,department=?,supervisor=?,condition_label=?,assigned_date=?,delivered_by=?,previous_owner=?,change_from=?,change_to=?,reason=?,date_invalid=0 WHERE id=?")
                ->execute([$person,$from['document'],$from['phone'],$from['department'],$from['supervisor'],$from['condition_label'],$date,$by,$to['person_name']?:$to['previous_owner'],$src,$dst,$notes,$dst]);
            $db->prepare("UPDATE lockers SET status=?,previous_owner=?,person_name=NULL,document=NULL,phone=NULL,department=NULL,supervisor=NULL,condition_label=NULL,assigned_date=NULL,delivered_by=NULL,change_from=NULL,change_to=?,reason=?,date_invalid=0 WHERE id=?")
                ->execute([$outcome,$person,$dst,"Traslado a $dst. $notes",$src]);
            $after=['source'=>get_lock($db,$src),'target'=>get_lock($db,$dst)];
            save_movement($db,$user,'Traslado',"$src → $dst",$person,"$person pasó de $src a $dst. Origen: $outcome. Gestionó: $by. $notes",['source'=>$from,'target'=>$to],$after);
            $message="Traslado de $src a $dst registrado.";
        } elseif ($action === 'status') {
            $id=field($d,'locker',12,true); $l=need_locker(get_lock($db,$id));
            if ($l['status']==='Asignado') fail('Primero libera el locker asignado.',409);
            $new=status_allowed(field($d,'status',20,true), ['Disponible','Sin llave','Dañado','Bloqueado','Ocupado','Revisión']);
            if (trim((string)$l['person_name'])!=='' && $new==='Disponible') fail('Hay un nombre registrado. Usa Revisar incidencia para validar el dato.',409);
            if ($notes==='') fail('Describe el motivo del cambio.');
            $db->prepare('UPDATE lockers SET status=?,reason=? WHERE id=?')->execute([$new,$notes,$id]);
            $after=get_lock($db,$id);
            save_movement($db,$user,'Estado físico',$id,(string)$l['person_name'],"{$l['status']} → $new. Responsable: $by. $notes",$l,$after);
            $message="Estado de $id actualizado a $new.";
        } elseif ($action === 'edit') {
            $id=field($d,'locker',12,true); $l=need_locker(get_lock($db,$id));
            if ($l['status']!=='Asignado') fail('Solo se editan asignaciones activas.',409);
            $name=field($d,'name',160,true);$dept=field($d,'department',120,true);$sup=field($d,'supervisor',160);
            $document=field($d,'document',30,true);$phone=field($d,'phone',30,true);
            $cond=status_allowed(field($d,'condition',30,true), ['Bueno','Regular','Malo']);
            $date=valid_date(field($d,'date',10,true),true);
            if ($notes==='') fail('Escribe la razón de la corrección para auditoría.');
            $oldName=trim((string)($l['person_name']??'')); $oldDoc=trim((string)($l['document']??''));
            $nameChanged=mb_strtolower($name,'UTF-8')!==mb_strtolower($oldName,'UTF-8');
            $docChanged=mb_strtolower($document,'UTF-8')!==mb_strtolower($oldDoc,'UTF-8');
            if ($nameChanged && $docChanged) fail('Para sustituir al colaborador, libera el locker y realiza una nueva asignación.',409);
            $db->prepare('UPDATE lockers SET person_name=?,document=?,phone=?,department=?,supervisor=?,condition_label=?,assigned_date=?,date_invalid=0 WHERE id=?')
               ->execute([$name,$document,$phone,$dept,$sup,$cond,$date,$id]);
            $after=get_lock($db,$id);
            save_movement($db,$user,'Corrección',$id,$name,"Datos corregidos por $by. Titular anterior: {$l['person_name']}. $notes",$l,$after);
            $message="Datos del locker $id actualizados.";
        } elseif ($action === 'reconcile') {
            $id=field($d,'locker',12,true); $l=need_locker(get_lock($db,$id));
            if ($l['status']==='Asignado') fail('Para corregir una asignación utiliza Editar.',409);
            $new=status_allowed(field($d,'status',20,true), ['Disponible','Asignado','Sin llave','Dañado','Bloqueado','Ocupado','Revisión']);
            if ($notes==='') fail('La revisión debe incluir una justificación.');
            if ($new==='Asignado') {
                $name=(string)$l['person_name'];
                if ($name==='' || strtolower(trim($name))==='ocupado') fail('No hay un nombre verificable para asignar. Registra una asignación nueva cuando esté disponible.');
                $date = $l['assigned_date'] ?: null;
                if (!$date || (int)$l['date_invalid']===1) fail('La fecha del titular no está validada. Corrige con soporte antes de activar.');
                $db->prepare('UPDATE lockers SET status=?,reason=? WHERE id=?')->execute([$new,$notes,$id]);
            } else {
                $db->prepare('UPDATE lockers SET status=?,previous_owner=COALESCE(NULLIF(person_name,\'\'),previous_owner),person_name=NULL,document=NULL,phone=NULL,department=NULL,supervisor=NULL,condition_label=NULL,assigned_date=NULL,delivered_by=NULL,date_invalid=0,reason=? WHERE id=?')
                    ->execute([$new,$notes,$id]);
            }
            $after=get_lock($db,$id);
            save_movement($db,$user,'Validación',$id,(string)$l['person_name'],"{$l['status']} → $new. Validó: $by. $notes",$l,$after);
            $message="Verificación de $id guardada.";
        } else fail('Operación desconocida.',404);
        $db->commit();
        if ($action === 'assign') {
            return ['ok'=>true,'message'=>$message,'certData'=>$certData];
        }
        return ['ok'=>true,'message'=>$message];
    } catch (Throwable $e) {
        if ($db->inTransaction()) $db->rollBack();
        throw $e;
    }
}

// Perfil del usuario autenticado (lectura de sesión, sin MySQL).
if ($method==='GET' && $resource==='profile') {
    respond(['ok'=>true, 'user'=>['id'=>(int)($user['id'] ?? 0), 'name'=>$user['name'], 'username'=>$user['username'], 'role'=>$isAdmin?'administrador':'operador', 'isAdmin'=>$isAdmin, 'canOffboarding'=>$canOffboarding]]);
}

try {
    $db=db();
    // Parsear cuerpo JSON una sola vez (el frontend envía POST con application/json).
    $body = json_decode((string) file_get_contents('php://input'), true);
    if (!is_array($body)) $body = [];
    // Salida de personal: administradores u operadores con offboarding.manage.
    // Lecturas por GET; process exige POST + CSRF más abajo.
    $offAction = (string) ($_GET['action'] ?? $body['action'] ?? '');
    if ($resource === 'offboarding' && in_array($offAction, ['search','getLockers'], true)) {
        if ($method !== 'GET') fail('Ruta no permitida.', 405);
        if (!$canOffboarding) fail('No tiene autorización para usar la salida de personal.', 403);
        if ($offAction === 'search') {
            $q = (string) ($_GET['q'] ?? '');
            if (mb_strlen($q, 'UTF-8') > 160) fail('Búsqueda demasiado larga.', 400);
            if (trim($q) === '') respond(['ok'=>false, 'message'=>'Parámetro de búsqueda vacío.'], 400);
            $results = search_former_collaborators($db, $q);
            respond(['ok'=>true, 'results'=>$results, 'query'=>$q]);
        }
        $person = (string) ($_GET['person'] ?? '');
        $department = (string) ($_GET['department'] ?? '');
        $document = (string) ($_GET['document'] ?? '');
        if ($person === '') respond(['ok'=>false, 'message'=>'Falta el parámetro person.'], 400);
        if (mb_strlen($person,'UTF-8') > 160 || mb_strlen($department,'UTF-8') > 120 || mb_strlen($document,'UTF-8') > 30) fail('Parámetros no válidos.', 400);
        $lockers = get_lockers_by_person($db, $person, $department, $document);
        respond(['ok'=>true, 'lockers'=>$lockers]);
    }
    if ($method==='GET' && $resource==='bootstrap') {
        // Movimientos paginados: la bitácora carga páginas bajo demanda.
        $movLimit = min(max(1, (int)($_GET['movementsLimit'] ?? 20)), 100);
        $movOffset = max(0, (int)($_GET['movementsOffset'] ?? 0));
        respond(['ok'=>true,'lockers'=>rows_lockers($db),'movements'=>rows_movements($db, $movLimit, $movOffset),
            'user'=>['id'=>(int)($user['id'] ?? 0),'name'=>$user['name'],'username'=>$user['username'],'role'=>$isAdmin?'administrador':'operador','isAdmin'=>$isAdmin,'canOffboarding'=>$canOffboarding],
            'csrf'=>csrf_token(), 'serverTime'=>date(DATE_ATOM)]);
    }
    // Dashboard: una sola pasada agrupada para indicadores + última operación.
    if ($method==='GET' && $resource==='dashboard') {
        $counts = $db->query('SELECT status, COUNT(*) AS c FROM lockers GROUP BY status')->fetchAll(PDO::FETCH_KEY_PAIR);
        $total = array_sum($counts);
        $available = (int) ($counts['Disponible'] ?? 0);
        $assigned = (int) ($counts['Asignado'] ?? 0);
        $warning = (int) ($counts['Dañado'] ?? 0) + (int) ($counts['Bloqueado'] ?? 0) + (int) ($counts['Revisión'] ?? 0);
        $lastMove = $db->query("SELECT id, action_name, person_name, created_at FROM movements ORDER BY id DESC LIMIT 1")->fetch();
        $lastMovement = null;
        if ($lastMove) {
            $lastMovement = [
                'id' => $lastMove['id'],
                'action' => $lastMove['action_name'],
                'person' => $lastMove['person_name'],
                'at' => $lastMove['created_at']
            ];
        }
        // Página opcional de la bitácora, sin descargar lockers ni el bootstrap completo.
        $page = min(max(1, (int)($_GET['page'] ?? 1)), 1000);
        $limit = min(max(1, (int)($_GET['limit'] ?? 20)), 100);
        $payload = ['ok'=>true,'totalLockers'=>$total,'available'=>$available,'assigned'=>$assigned,
            'warning'=>$warning,'statusCounts'=>$counts,'lastMovement'=>$lastMovement,
            'movements'=>rows_movements($db, $limit, ($page - 1) * $limit),
            'historyPage'=>$page,'serverTime'=>date(DATE_ATOM)];
        if ((string)($_GET['stats'] ?? '') === '1') $payload['movementStats'] = movement_stats($db);
        respond($payload);
    }
    // Historial individual por locker (paginado, sin PII/snapshots).
    if ($method === 'GET' && $resource === 'locker-movements') {
        $lockerId = trim((string) ($_GET['locker_id'] ?? ''));
        if ($lockerId === '' || !preg_match('/^\d{1,2}-\d{2}$/', $lockerId)) fail('Locker no válido.', 400);
        $exists = $db->prepare('SELECT 1 FROM lockers WHERE id = ? LIMIT 1');
        $exists->execute([$lockerId]);
        if (!$exists->fetchColumn()) fail('No se encontró el locker.', 404);
        $limit = max(1, min(20, (int) ($_GET['limit'] ?? 10)));
        $offset = max(0, (int) ($_GET['offset'] ?? 0));
        $q = $db->prepare("SELECT id, action_name, locker_id, actor_name, detail, snapshot_before, snapshot_after, DATE_FORMAT(created_at,'%Y-%m-%dT%H:%i:%s') AS at
            FROM movements
            WHERE locker_id = ? OR locker_id = CONCAT(?, ' → ', ?) OR locker_id LIKE CONCAT(?, ' → %') OR locker_id LIKE CONCAT('% → ', ?)
            ORDER BY created_at DESC, id DESC
            LIMIT ? OFFSET ?");
        $q->bindValue(1, $lockerId);
        $q->bindValue(2, $lockerId);
        $q->bindValue(3, $lockerId);
        $q->bindValue(4, $lockerId);
        $q->bindValue(5, $lockerId);
        $q->bindValue(6, $limit, PDO::PARAM_INT);
        $q->bindValue(7, $offset, PDO::PARAM_INT);
        $q->execute();
        $rows = [];
        while ($r = $q->fetch()) {
            $before = json_decode((string) ($r['snapshot_before'] ?? ''), true);
            $after = json_decode((string) ($r['snapshot_after'] ?? ''), true);
            $rows[] = [
                'id' => (int) $r['id'],
                'type' => $r['action_name'],
                'locker' => $r['locker_id'],
                'by' => $r['actor_name'],
                'description' => $r['detail'] ?? '',
                'from' => is_array($before) ? (string) ($before['status'] ?? '') : '',
                'to' => is_array($after) ? (string) ($after['status'] ?? '') : '',
                'at' => $r['at'] ?? '',
            ];
        }
        respond(['ok' => true, 'lockerId' => $lockerId, 'movements' => $rows, 'limit' => $limit, 'offset' => $offset, 'hasMore' => count($rows) === $limit]);
    }
    // Endpoint acta de asignación: genera/descarga el acta de un locker asignado identificado exactamente.
    if ($resource === 'assignment-certificate') {
        if ($method !== 'POST') fail('Ruta no permitida.', 405);
        if (!csrf_valid((string) ($_SERVER['HTTP_X_CSRF_TOKEN'] ?? ''))) fail('Sesión del formulario vencida. Recarga la página.', 403);
        if (!$isAdmin) fail('No tiene permiso para consultar el acta de asignación.', 403);
        try {
            $lockerId = field($body, 'locker_id', 12, true);
            // Consultar el locker asignado EXACTAMENTE por su identificador (nunca el último global).
            $stmt = $db->prepare("SELECT l.id AS locker_id, l.block_no, l.locker_no, l.person_name, l.department, l.supervisor, l.assigned_date, l.document, l.phone FROM lockers l WHERE l.id=? AND l.status='Asignado' LIMIT 1");
            $stmt->execute([$lockerId]);
            $assignment = $stmt->fetch();
            if (!$assignment) { respond(['ok'=>false,'message'=>'No se encontró una asignación activa para ese casillero.']); return; }
            // Obtener el actor del último movimiento de asignación de ese locker.
            $movementStmt = $db->prepare("SELECT actor_name FROM movements WHERE locker_id = ? AND action_name='Asignación' ORDER BY id DESC LIMIT 1");
            $movementStmt->execute([$lockerId]);
            $movement = $movementStmt->fetch();
            $actorName = $movement ? $movement['actor_name'] : 'Administrador';
            $year = $assignment['assigned_date'] ? date('Y', strtotime($assignment['assigned_date'])) : date('Y');
            $certData = [
                'locker_id' => $assignment['locker_id'],
                'locker_number' => $assignment['locker_no'],
                'block_number' => $assignment['block_no'],
                'student_name' => $assignment['person_name'] ?? 'No asignado',
                'document' => $assignment['document'] ?? '',
                'phone' => $assignment['phone'] ?? '',
                'department' => $assignment['department'] ?? 'No asignado',
                'supervisor' => $assignment['supervisor'] ?? 'No asignado',
                'assignment_year' => $year,
                'assignment_date' => $assignment['assigned_date'] ?? date('d/m/Y'),
                'assigned_by' => $actorName,
            ];
            respond(['ok'=>true,'certData'=>$certData,'lockerId'=>$assignment['locker_id']]);
        } catch (Throwable $e) {
            error_log('Assignment certificate error: ' . $e->getMessage());
            respond(['ok'=>false,'message'=>'Error al generar el acta de asignación.']);
        }
    }
    if ($method==='GET' && $resource==='export') {
        $type=(string)($_GET['type']??'');$now=date('Y-m-d_H-i');
        if ($type==='inventory') {
            // Solo administradores pueden exportar inventario completo.
            if (!$isAdmin) fail('No tiene permiso para exportar el inventario.', 403);
            require_once dirname(__DIR__) . '/private/export_excel.php';
            gs_export_excel('inventory', rows_lockers($db));
        }
        if ($type==='history') {
            // Solo administradores pueden exportar historial completo.
            if (!$isAdmin) fail('No tiene permiso para exportar el historial.', 403);
            $total = (int) $db->query('SELECT COUNT(*) FROM movements')->fetchColumn();
            if ($total > 10000) fail('La bitácora supera 10000 movimientos. Utilice exportaciones por periodos.', 413);
            require_once dirname(__DIR__) . '/private/export_excel.php';
            gs_export_excel('history', rows_movements($db, null));
        }
        if ($type==='backup') {
            // Exportación operativa (no respaldo completo de BD). Excluye PII sensible por diseño.
            if (!$isAdmin) fail('Solo un administrador puede descargar la exportación operativa.', 403);
            header('Content-Type: application/json; charset=utf-8');
            header('Content-Disposition: attachment; filename="lockers_export_operativa_'.$now.'.json"');
            $movements = rows_movements($db, null);
            $totalMovements = (int) $db->query('SELECT COUNT(*) FROM movements')->fetchColumn();
            echo json_encode([
                'exportedAt' => date(DATE_ATOM),
                'exportType' => 'operativa',
                'includesSensitivePii' => false,
                'backupNotice' => 'No sustituye un respaldo completo de MariaDB. Los respaldos completos se realizan con scripts SQL cifrados.',
                'lockers' => rows_lockers($db),
                'movements' => $movements,
                'movementsTotal' => $totalMovements,
                'movementsLimit' => 50000,
                'movementsTruncated' => $totalMovements > count($movements),
            ], JSON_UNESCAPED_UNICODE|JSON_PRETTY_PRINT|JSON_INVALID_UTF8_SUBSTITUTE);
            exit;
        }
        fail('Exportación no reconocida.',404);
    }
    if ($method!=='POST') fail('Ruta no permitida.',405);
    if (!csrf_valid((string)($_SERVER['HTTP_X_CSRF_TOKEN']??''))) fail('Sesión del formulario vencida. Recarga la página.',403);
    if ((int)($_SERVER['CONTENT_LENGTH']??0)>20000) fail('Formulario demasiado grande.',413);
    if (!is_array($body)) fail('Solicitud JSON inválida.',400);
    if ($method==='POST' && $resource==='profile' && ($body['action'] ?? '')!=='change-password') {
        $name=field($body,'name',120,true);
        $username=field($body,'username',60,true);
        if (!preg_match('/^[A-Za-z0-9._-]{3,60}$/', $username)) fail('El usuario solo admite letras, números, punto, guion y guion bajo (3-60).', 400);
        $exists=$db->prepare('SELECT id FROM users WHERE username=? AND id<>? LIMIT 1');
        $exists->execute([$username,(int)$user['id']]);
        if ($exists->fetch()) fail('Ese nombre de usuario ya está en uso.', 409);
        $db->prepare('UPDATE users SET display_name=?, username=? WHERE id=?')->execute([$name,$username,(int)$user['id']]);
        $_SESSION['user']['name']=$name;
        $_SESSION['user']['username']=$username;
        $_SESSION['username']=$username;
        respond(['ok'=>true,'message'=>'Perfil actualizado correctamente.','user'=>['id'=>(int)$user['id'],'name'=>$name,'username'=>$username,'role'=>$isAdmin?'administrador':'operador','isAdmin'=>$isAdmin,'canOffboarding'=>$canOffboarding]]);
    }
    if ($method==='POST' && $resource==='profile' && isset($body['action']) && $body['action']==='change-password') {
        // Verify current password
        $currentPassword = field($body, 'current_password', 512, true);
        $newPassword = field($body, 'new_password', 512, true);
        $confirmPassword = field($body, 'confirm_password', 512, true);
        if ($newPassword !== $confirmPassword) fail('Las contraseñas nuevas no coinciden.', 400);
        $len = mb_strlen($newPassword, 'UTF-8');
        if ($len < 12 || $len > 128) fail('La contraseña nueva debe tener de 12 a 128 caracteres.', 400);
        // Verify current password against hash in DB
        $q = $db->prepare('SELECT password_hash FROM users WHERE id = ? LIMIT 1');
        $q->execute([(int) $user['id']]);
        $account = $q->fetch();
        if (!$account || !password_verify($currentPassword, (string) $account['password_hash'])) fail('La contraseña actual es incorrecta.', 400);
        $newHash = password_hash($newPassword, PASSWORD_DEFAULT);
        $db->beginTransaction();
        try {
            $db->prepare('UPDATE users SET password_hash = ? WHERE id = ?')->execute([$newHash, (int) $user['id']]);
            if (!revoke_user_sessions((int) $user['id'])) throw new RuntimeException('No se pudieron revocar las sesiones.');
            $db->commit();
        } catch (Throwable $e) {
            if ($db->inTransaction()) $db->rollBack();
            error_log('Change password error: ' . $e->getMessage());
            fail('No se pudo actualizar la contraseña. Inténtalo de nuevo.', 500);
        }
        respond(['ok'=>true,'message'=>'Contraseña actualizada correctamente. Las sesiones anteriores han sido revocadas.','user'=>['id'=>(int)$user['id'],'name'=>$user['name'],'username'=>$user['username'],'role'=>$isAdmin?'administrador':'operador','isAdmin'=>$isAdmin,'canOffboarding'=>$canOffboarding]]);
    }
    if ($method==='POST' && $resource==='users' && isset($body['action']) && $body['action']==='deactivate') {
        // Only admins can deactivate users
        if (!$isAdmin) fail('No tiene permiso para desactivar usuarios.', 403);
        $targetId = (int) ($body['user_id'] ?? 0);
        if ($targetId === 0) fail('ID de usuario inválido.', 400);
        $db->beginTransaction();
        try {
            // Bloquear la fila del usuario objetivo para evitar condiciones de carrera.
            $q = $db->prepare('SELECT id, username, role, active FROM users WHERE id = ? FOR UPDATE');
            $q->execute([$targetId]);
            $account = $q->fetch();
            if (!$account) fail('Usuario no encontrado.', 404);
            if ((int) ($account['active'] ?? 0) !== 1) fail('El usuario ya está desactivado.', 409);
            // Evitar desactivar al último administrador activo (bloquea filas de admin activo).
            if ((string) $account['role'] === 'administrador') {
                $adminCount = (int) $db->query("SELECT id FROM users WHERE role='administrador' AND active=1 FOR UPDATE")->rowCount();
                if ($adminCount <= 1) fail('No se puede desactivar al último administrador activo.', 403);
            }
            // Soft delete: no eliminar físicamente, conservar movimientos históricos.
            $db->prepare('UPDATE users SET active = 0 WHERE id = ?')->execute([$targetId]);
            // Registrar quién realizó la desactivación.
            error_log('User deactivation: targetId='.$targetId.' targetUser='.(string)$account['username'].' deactivatedBy='.(string)($user['username']??''));
            if (!revoke_user_sessions($targetId)) throw new RuntimeException('No se pudieron revocar las sesiones.');
            $db->commit();
            respond(['ok'=>true,'message'=>'Usuario desactivado correctamente. Las sesiones han sido revocadas.','deactivated_by'=>(string)($user['username']??'')]);
        } catch (Throwable $e) {
            if ($db->inTransaction()) $db->rollBack();
            error_log('User deactivation error: ' . $e->getMessage());
            fail('No se pudo desactivar el usuario.', 500);
        }
    }
    if ($method==='POST' && $resource==='offboarding' && isset($body['action']) && $body['action']==='process') {
        if (!$canOffboarding) fail('No tiene autorización para liberar lockers.', 403);
        // Normalizar lockerIds: array o cadena separada por comas; IDs VARCHAR únicos y no vacíos.
        $rawIds = $body['lockerIds'] ?? [];
        if (is_string($rawIds)) $rawIds = preg_split('/\s*,\s*/', $rawIds, -1, PREG_SPLIT_NO_EMPTY);
        if (!is_array($rawIds)) $rawIds = [];
        $person = field($body, 'person', 160);
        $department = field($body, 'department', 120);
        $document = field($body, 'document', 30);
        $reason = field($body, 'reason', 100, true);
        $notes = field($body, 'notes', 1500);
        $outcome = field($body, 'outcome', 20);
        $date = valid_date(field($body, 'date', 10), false);
        if (empty($rawIds)) fail('No hay lockers seleccionados.', 400);
        if ($person === '') fail('No hay colaborador seleccionado.', 400);
        if ($reason === '') fail('Debe indicar un motivo de salida.', 400);
        $result = process_offboarding($db, $user, $rawIds, $reason, $outcome, $date, $notes, $person, $department, $document);
        respond($result);
    }
    respond(do_action($db,$user,$resource,$body));
} catch (PDOException $e) {
    error_log('LockerFlow PDO: '.$e->getMessage());
    if ($e->getCode()==='40001' || in_array((int)($e->errorInfo[1]??0),[1205,1213],true)) fail('Otro usuario modificó un locker al mismo tiempo. Intenta de nuevo.',409);
    fail('No se pudo completar la operación en MySQL. Revisa la conexión y vuelve a intentar.',503);
} catch (Throwable $e) {
    error_log('LockerFlow API: '.$e->getMessage());
    fail('No fue posible completar el cambio. Inténtalo de nuevo.',500);
}
