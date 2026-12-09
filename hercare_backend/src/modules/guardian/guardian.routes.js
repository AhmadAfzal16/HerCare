const { Router } = require('express');
const rateLimit = require('express-rate-limit');
const { authenticate } = require('../../middleware/auth');
const ctrl = require('./guardian.controller');
const trends = require('./guardian.trends');
const support = require('./guardian.support');
const guardianService = require('./guardian.service');
const { AppError } = require('../../middleware/error_handler');
const { accountScope } = require('../../middleware/account_scope');
const {
  validateAcceptInvite,
  validateGetReports,
  validateGenerateReport,
  validateReportId,
  validateGetDashboard,
  validateGetAlerts,
  validateMarkAlertsRead,
  validateSupportRequest,
} = require('./guardian.validator');

const router = Router();
router.use(authenticate, accountScope('X-Guardian-Account-Id'));

const inviteLimiter = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 10,
  standardHeaders: true,
  legacyHeaders: false,
  message: { success: false, message: 'Too many invite attempts. Please try again later.' },
});

router.post('/invite', inviteLimiter, ctrl.generateInvite);
router.post('/invite/refresh', inviteLimiter, ctrl.refreshInvite);
router.post('/accept', inviteLimiter, validateAcceptInvite, ctrl.acceptInvite);
router.get('/link', ctrl.getLink);
router.delete('/link', ctrl.revokeLink);

router.get('/dashboard', validateGetDashboard, ctrl.getDashboard);
router.get('/wellbeing-trends', accountScope('X-Guardian-Account-Id', { required: true }), async (req, res, next) => {
  try { res.json({ success: true, data: await trends.getTrends(req.user.userId, req.user.role) }); }
  catch (error) { next(error); }
});

router.get('/reports', validateGetReports, ctrl.getReports);
router.get('/reports/:id', validateReportId, ctrl.getReportById);
router.post('/reports/generate', validateGenerateReport, ctrl.generateReport);

router.get('/alerts', validateGetAlerts, ctrl.getAlerts);
router.patch('/alerts/read', validateMarkAlertsRead, ctrl.markAlertsRead);

const requireAccount = accountScope('X-Guardian-Account-Id', { required: true });
const respond = (action) => async (req, res, next) => {
  try { res.json({ success: true, data: await action(req) }); }
  catch (error) { next(error); }
};
router.get('/support-requests', requireAccount,
  respond((req) => support.list(req.user.userId, req.user.role)));
router.post('/support-requests', requireAccount, validateSupportRequest,
  respond((req) => support.create(req.user.userId, req.user.role, req.body)));
router.patch('/support-requests/:id/accept', requireAccount, validateReportId,
  respond((req) => support.accept(req.user.userId, req.user.role, req.params.id)));
router.patch('/alerts/:id/check-in', requireAccount, validateReportId, respond((req) => {
  if (req.user.role !== 'guardian') throw new AppError('Only guardians can record check-ins.', 403);
  return guardianService.recordAlertCheckIn(req.user.userId, req.params.id);
}));

module.exports = router;
