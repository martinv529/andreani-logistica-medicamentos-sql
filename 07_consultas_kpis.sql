/* =====================================================================
   TP Ingeniería de Datos I - ANDREANI
   Etapa 2 - Script 07: consultas de negocio e indicadores (KPI).

   Fecha de corte de los indicadores: 30/10/2026 (cierre del período
   simulado). En operación real se usaría CAST(GETDATE() AS DATE).
   ===================================================================== */

USE AndreaniLogistica;
GO
SET ANSI_NULLS ON;
GO
SET QUOTED_IDENTIFIER ON;
GO

/* =====================================================================
   K1. PEDIDOS ENTREGADOS A TIEMPO (P1)
   Pedidos cuya fecha comprometida ya venció y que fueron recibidos
   completos en o antes de esa fecha / pedidos con fecha comprometida
   vencida (excluye rechazados en la validación).
   ===================================================================== */

DECLARE @fecha_corte DATE = '2026-10-30';

-- K1 global
SELECT
    COUNT(*)                                                    AS pedidos_evaluados,
    SUM(CASE WHEN cumplimiento = 'A_TIEMPO'   THEN 1 ELSE 0 END) AS a_tiempo,
    SUM(CASE WHEN cumplimiento = 'TARDE'      THEN 1 ELSE 0 END) AS tarde,
    SUM(CASE WHEN cumplimiento = 'INCUMPLIDO' THEN 1 ELSE 0 END) AS incumplidos,
    CAST(100.0 * SUM(CASE WHEN cumplimiento = 'A_TIEMPO' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS k1_pct_a_tiempo
FROM dbo.fn_cumplimiento_pedidos(@fecha_corte);

-- K1 por empresa cliente y por zona de destino (GROUPING SETS: un solo
-- recorrido devuelve los dos cortes y el total)
SELECT
    CASE WHEN GROUPING(e.razon_social) = 0 THEN 'Empresa' WHEN GROUPING(d.zona) = 0 THEN 'Zona' ELSE 'Total' END AS corte,
    COALESCE(e.razon_social, d.zona, 'Todos')                    AS valor,
    COUNT(*)                                                     AS pedidos,
    SUM(CASE WHEN c.cumplimiento = 'A_TIEMPO' THEN 1 ELSE 0 END) AS a_tiempo,
    CAST(100.0 * SUM(CASE WHEN c.cumplimiento = 'A_TIEMPO' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_a_tiempo
FROM dbo.fn_cumplimiento_pedidos(@fecha_corte) c
JOIN dbo.EmpresaCliente e ON e.id_empresa = c.id_empresa
JOIN dbo.Destino d        ON d.id_destino = c.id_destino
GROUP BY GROUPING SETS ((e.razon_social), (d.zona), ())
ORDER BY corte, pct_a_tiempo;

-- Detalle de los pedidos no cumplidos y su causa
SELECT
    c.nro_orden, e.razon_social AS empresa, d.nombre AS destino,
    c.fecha_comprometida, c.fecha_entrega_completa, c.cumplimiento,
    DATEDIFF(DAY, c.fecha_comprometida, ISNULL(c.fecha_entrega_completa, @fecha_corte)) AS dias_de_atraso,
    STUFF((SELECT DISTINCT '; ' + i.descripcion
           FROM dbo.Incidencia i
           LEFT JOIN dbo.Picking pk       ON pk.id_picking = i.id_picking
           LEFT JOIN dbo.CargaDespacho cd ON cd.id_carga = i.id_carga
           LEFT JOIN dbo.ContenidoCaja cc ON cc.id_caja = cd.id_caja
           LEFT JOIN dbo.Picking pk2      ON pk2.id_picking = cc.id_picking
           WHERE c.id_pedido IN (i.id_pedido, pk.id_pedido, pk2.id_pedido)
           FOR XML PATH('')), 1, 2, '') AS incidencias_asociadas
FROM dbo.fn_cumplimiento_pedidos(@fecha_corte) c
JOIN dbo.EmpresaCliente e ON e.id_empresa = c.id_empresa
JOIN dbo.Destino d        ON d.id_destino = c.id_destino
WHERE c.cumplimiento <> 'A_TIEMPO'
ORDER BY c.fecha_comprometida;
GO

/* =====================================================================
   K2. STOCK PRÓXIMO A VENCER (P3)
   Unidades en lotes habilitados que vencen en los próximos 90 días /
   unidades en lotes habilitados vigentes.
   ===================================================================== */

DECLARE @fecha_corte DATE = '2026-10-30';
DECLARE @horizonte INT = 90;

SELECT
    SUM(CASE WHEN fecha_vencimiento <= DATEADD(DAY, @horizonte, @fecha_corte) THEN stock_actual ELSE 0 END) AS unidades_por_vencer,
    SUM(stock_actual)                                                                                       AS unidades_vigentes,
    CAST(100.0 * SUM(CASE WHEN fecha_vencimiento <= DATEADD(DAY, @horizonte, @fecha_corte) THEN stock_actual ELSE 0 END)
         / NULLIF(SUM(stock_actual), 0) AS DECIMAL(5,1))                                                    AS k2_pct_por_vencer
FROM dbo.vw_StockLote
WHERE estado_lote = 'HABILITADO'
  AND fecha_vencimiento > @fecha_corte;

-- Detalle: lotes que requieren atención (por vencer, vencidos con stock o bloqueados)
SELECT
    producto, empresa_titular, nro_lote, zona, fecha_vencimiento,
    DATEDIFF(DAY, @fecha_corte, fecha_vencimiento) AS dias_para_vencer,
    stock_actual,
    CASE
        WHEN estado_lote = 'BLOQUEADO'           THEN 'BLOQUEADO (alerta sanitaria)'
        WHEN fecha_vencimiento <= @fecha_corte   THEN 'VENCIDO CON STOCK: dar de baja'
        ELSE 'POR VENCER: priorizar salida / avisar al cliente'
    END AS situacion
FROM dbo.vw_StockLote
WHERE stock_actual > 0
  AND (estado_lote = 'BLOQUEADO'
       OR fecha_vencimiento <= DATEADD(DAY, @horizonte, @fecha_corte))
ORDER BY fecha_vencimiento;
GO

/* =====================================================================
   K3. OPERACIONES DE PICKING BLOQUEADAS (P4)
   Pickings bloqueados / pickings resueltos (confirmados + bloqueados)
   en el período.
   ===================================================================== */

DECLARE @desde DATE = '2026-10-01', @hasta DATE = '2026-10-30';

SELECT
    COUNT(*)                                                 AS pickings_resueltos,
    SUM(CASE WHEN estado = 'BLOQUEADO' THEN 1 ELSE 0 END)     AS pickings_bloqueados,
    CAST(100.0 * SUM(CASE WHEN estado = 'BLOQUEADO' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS k3_pct_bloqueado
FROM dbo.Picking
WHERE estado IN ('CONFIRMADO','BLOQUEADO')
  AND CAST(fecha_hora_resolucion AS DATE) BETWEEN @desde AND @hasta;

-- Bloqueos por motivo, con su participación en el total de bloqueos
SELECT
    motivo_bloqueo,
    COUNT(*) AS bloqueos,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS pct_de_los_bloqueos
FROM dbo.Picking
WHERE estado = 'BLOQUEADO'
  AND CAST(fecha_hora_resolucion AS DATE) BETWEEN @desde AND @hasta
GROUP BY motivo_bloqueo
ORDER BY bloqueos DESC;

-- Tasa de bloqueo por operario, con ranking (función de ventana)
WITH por_operario AS (
    SELECT
        o.legajo,
        o.apellido + ', ' + o.nombre AS operario,
        COUNT(*) AS resueltos,
        SUM(CASE WHEN p.estado = 'BLOQUEADO' THEN 1 ELSE 0 END) AS bloqueados
    FROM dbo.Picking p
    JOIN dbo.Operario o ON o.id_operario = p.id_operario
    WHERE p.estado IN ('CONFIRMADO','BLOQUEADO')
      AND CAST(p.fecha_hora_resolucion AS DATE) BETWEEN @desde AND @hasta
    GROUP BY o.legajo, o.apellido, o.nombre
)
SELECT
    legajo, operario, resueltos, bloqueados,
    CAST(100.0 * bloqueados / resueltos AS DECIMAL(5,1)) AS pct_bloqueado,
    RANK() OVER (ORDER BY 1.0 * bloqueados / resueltos DESC) AS ranking
FROM por_operario
ORDER BY ranking, legajo;
GO

/* =====================================================================
   TRAZABILIDAD POR LOTE (P2) - funcionalidad central
   Caso: lote TZ25B07 de Trastuzumab, bloqueado por alerta sanitaria.
   ===================================================================== */

DECLARE @id_lote INT = (SELECT id_lote FROM dbo.Lote WHERE nro_lote = 'TZ25B07');

-- Recorrido completo: pedidos, cantidades, cajas, rutas y resultado
SELECT producto, nro_lote, estado_lote, nro_orden, empresa_cliente, cantidad_confirmada,
       cantidad_en_caja, codigo_qr, id_ruta, fecha_ruta, patente, destino, localidad,
       resultado, fecha_hora_recepcion, temperatura_recepcion
FROM dbo.fn_trazabilidad_lote(@id_lote)
ORDER BY fecha_hora_picking, codigo_qr, fecha_hora_recepcion;

-- Destinatarios que recibieron efectivamente unidades del lote (lista para el retiro)
SELECT destino, localidad,
       SUM(cantidad_en_caja)      AS unidades_recibidas,
       MIN(fecha_hora_recepcion)  AS primera_recepcion,
       MAX(fecha_hora_recepcion)  AS ultima_recepcion
FROM dbo.fn_trazabilidad_lote(@id_lote)
WHERE resultado = 'RECIBIDA'
GROUP BY destino, localidad
ORDER BY destino;
GO

/* =====================================================================
   CONSULTAS OPERATIVAS
   ===================================================================== */

-- P5. Stock disponible por producto, lote y zona, con el total del producto
SELECT
    producto, nro_lote, zona, fecha_vencimiento, estado_lote,
    stock_actual, cantidad_asignada, stock_disponible,
    SUM(CASE WHEN estado_lote = 'HABILITADO' AND fecha_vencimiento > '2026-10-30' THEN stock_disponible ELSE 0 END)
        OVER (PARTITION BY codigo_producto) AS disponible_utilizable_producto
FROM dbo.vw_StockLote
ORDER BY codigo_producto, fecha_vencimiento;

-- P6. Cajas que no fueron recibidas: rechazadas sin reprogramar, pendientes o sin cargar
SELECT id_caja, codigo_qr, destino, zona, requiere_frio, unidades, estado_actual,
       fecha_ruta, cantidad_cargas
FROM dbo.vw_EstadoCaja
WHERE estado_actual <> 'RECIBIDA'
ORDER BY estado_actual, fecha_hora_armado;

-- Historial de reprogramaciones: cajas con más de una carga
SELECT ec.codigo_qr, ec.destino, r.fecha AS fecha_ruta, cd.resultado, cd.fecha_hora_recepcion, i.descripcion
FROM dbo.vw_EstadoCaja ec
JOIN dbo.CargaDespacho cd ON cd.id_caja = ec.id_caja
JOIN dbo.Entrega en       ON en.id_entrega = cd.id_entrega
JOIN dbo.Ruta r           ON r.id_ruta = en.id_ruta
LEFT JOIN dbo.Incidencia i ON i.id_carga = cd.id_carga
WHERE ec.cantidad_cargas > 1
ORDER BY ec.codigo_qr, cd.fecha_hora_carga;
GO
